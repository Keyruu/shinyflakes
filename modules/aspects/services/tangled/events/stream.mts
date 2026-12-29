/**
 * The knot's event stream (com.atproto.sync.subscribeRepos), decoded and
 * handed to handlers. Each handler has its own queue and cursor, so one that
 * fails neither blocks the others nor loses events: the process exits, systemd
 * restarts it, and the knot replays what that handler has not finished.
 */
import { readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";

export function env(name: string): string {
  const value = process.env[name];
  if (!value) throw new Error(`${name} is not set`);
  return value;
}

export type RecordEvent = {
  kind: "record";
  seq: number;
  /** DID of the repo the record belongs to */
  repo: string;
  action: "create" | "update" | "delete";
  collection: string;
  rkey: string;
  /** Absent for deletes */
  record?: any;
};

export type PushEvent = {
  kind: "push";
  seq: number;
  repo: string;
  pusher: string;
  edits: { name: string; old?: string; new?: string }[];
};

export type KnotEvent = RecordEvent | PushEvent;

export type Handler<State = any> = {
  /** Names the state file, so renaming a handler makes it start afresh */
  name: string;
  /** Runs on every start, before any event */
  start?(): Promise<void>;
  /** `state` is saved with the cursor once this returns. Must tolerate repeats. */
  handle(event: KnotEvent, state: State): Promise<void>;
};

class Cid {
  hex: string;
  constructor(bytes: Uint8Array) {
    this.hex = Buffer.from(bytes).toString("hex");
  }
}

/** The CBOR subset atproto uses (DAG-CBOR: definite lengths, tag 42 links). */
class Decoder {
  buf: Buffer;
  pos = 0;
  constructor(buf: Buffer) {
    this.buf = buf;
  }

  take(length: number): Buffer {
    if (this.pos + length > this.buf.length) throw new Error("truncated CBOR");
    return this.buf.subarray(this.pos, (this.pos += length));
  }

  varint(): number {
    let value = 0;
    for (let scale = 1; ; scale *= 128) {
      const byte = this.take(1)[0];
      value += (byte & 0x7f) * scale;
      if (byte < 0x80) return value;
    }
  }

  value(): any {
    const head = this.take(1)[0];
    const major = head >> 5;
    const info = head & 0x1f;
    if (major === 7) {
      if (info === 20 || info === 21) return info === 21;
      if (info === 22) return null;
      if (info === 27) return this.take(8).readDoubleBE();
      throw new Error(`unsupported CBOR simple value ${info}`);
    }
    if (info > 27) throw new Error(`unsupported CBOR length ${info}`);
    const arg =
      info < 24 ? info
      : info === 27 ? Number(this.take(8).readBigUInt64BE())
      : this.take(1 << (info - 24)).readUIntBE(0, 1 << (info - 24));
    switch (major) {
      case 0: return arg;
      case 1: return -1 - arg;
      case 2: return this.take(arg);
      case 3: return this.take(arg).toString("utf8");
      case 4: return Array.from({ length: arg }, () => this.value());
      case 5: return Object.fromEntries(Array.from({ length: arg }, () => [this.value(), this.value()]));
      default: {
        const tagged = this.value();
        // links are the CID after a zero byte
        return arg === 42 ? new Cid(tagged.subarray(1)) : tagged;
      }
    }
  }
}

/** Blocks of a CAR file by CID. The knot only writes CIDv1 with sha-256. */
function carBlocks(car: Buffer): Map<string, Buffer> {
  const blocks = new Map<string, Buffer>();
  const reader = new Decoder(car);
  reader.take(reader.varint()); // header
  while (reader.pos < car.length) {
    const section = reader.take(reader.varint());
    blocks.set(new Cid(section.subarray(0, 36)).hex, section.subarray(36));
  }
  return blocks;
}

class StreamError extends Error {
  code: string;
  constructor(code: string, message = "") {
    super(`knot refused the stream: ${code} ${message}`);
    this.code = code;
  }
}

export function decodeFrame(data: Buffer): KnotEvent[] {
  const decoder = new Decoder(data);
  const header = decoder.value();
  const body = decoder.value();
  if (header.op !== 1) throw new StreamError(body.error, body.message);
  if (header.t === "org.tangled.git.pushEvent") {
    return [{ kind: "push", seq: body.seq, repo: body.repo, pusher: body.pusher, edits: body.edits ?? [] }];
  }
  if (header.t !== "#commit") return [];
  const blocks = carBlocks(body.blocks);
  return body.ops.map((op: any): RecordEvent => {
    const [collection, rkey] = op.path.split("/");
    const block = op.cid && blocks.get(op.cid.hex);
    return {
      kind: "record",
      seq: body.seq,
      repo: body.repo,
      action: op.action,
      collection,
      rkey,
      record: block ? new Decoder(block).value() : undefined,
    };
  });
}

type Saved = { cursor: number; state: any };

function load(file: string): Saved | undefined {
  try {
    return JSON.parse(readFileSync(file, "utf8"));
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return undefined;
    throw error;
  }
}

function save(file: string, saved: Saved): void {
  writeFileSync(`${file}.tmp`, JSON.stringify(saved));
  renameSync(`${file}.tmp`, file);
}

export function run(knot: string, stateDir: string, handlers: Handler[]): void {
  let ws: WebSocket | undefined;
  let stopping = false;

  /** Lets the other handlers finish their queue, then exits for a restart. */
  function stop(reason: string): void {
    console.error(reason);
    if (stopping) return;
    stopping = true;
    ws?.close();
    void Promise.all(workers.map((worker) => worker.queue)).then(() => process.exit(1));
  }

  const workers = handlers.map((handler) => {
    const file = join(stateDir, `${handler.name}.json`);
    const saved = load(file);
    // A new handler starts at the present. Sequence numbers are Unix microseconds.
    // Saved right away, so a restart before its first event doesn't skip any.
    const current: Saved = saved ?? { cursor: Date.now() * 1000, state: {} };
    if (!saved) save(file, current);
    let failed = false;
    const worker = {
      resumeAt: saved?.cursor,
      queue: Promise.resolve(),
      enqueue(job: () => Promise<void> | void) {
        worker.queue = worker.queue.then(async () => {
          if (failed) return;
          try {
            await job();
          } catch (error) {
            failed = true;
            stop(`${handler.name} failed: ${error instanceof Error ? error.message : error}`);
          }
        });
      },
      accept(events: KnotEvent[]) {
        // a commit's events share one sequence number, so they are saved together
        const seq = events[0].seq;
        worker.enqueue(async () => {
          if (seq <= current.cursor) return;
          for (const event of events) await handler.handle(event, current.state);
          current.cursor = seq;
          save(file, current);
        });
      },
    };
    if (handler.start) worker.enqueue(() => handler.start!());
    return worker;
  });

  function connect(cursor?: number): void {
    const query = cursor === undefined ? "" : `?cursor=${cursor}`;
    const socket = new WebSocket(`${knot.replace(/^http/, "ws")}/xrpc/com.atproto.sync.subscribeRepos${query}`);
    ws = socket;
    socket.binaryType = "arraybuffer";
    socket.onopen = () => console.log(`connected to the knot${query && `, resuming at ${cursor}`}`);
    socket.onmessage = ({ data }: MessageEvent<ArrayBuffer>) => {
      if (stopping || ws !== socket) return;
      try {
        const events = decodeFrame(Buffer.from(data));
        if (events.length > 0) for (const worker of workers) worker.accept(events);
      } catch (error) {
        if (error instanceof StreamError && error.code === "FutureCursor" && cursor !== undefined) {
          // Nothing has happened since a handler first started: go live.
          connect();
          socket.close();
          return;
        }
        stop(`reading the event stream failed: ${error instanceof Error ? error.message : error}`);
      }
    };
    socket.onclose = ({ code }) => {
      if (ws === socket) stop(`event stream closed (${code})`);
    };
  }

  const cursors = workers.flatMap(({ resumeAt }) => (resumeAt === undefined ? [] : [resumeAt]));
  connect(cursors.length > 0 ? Math.min(...cursors) : undefined);
}
