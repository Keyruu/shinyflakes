/**
 * Sends pull requests, issues and comments on the knot's public repos to
 * Gotify. Private repos are not on the stream. A pull request and an issue are
 * both a "ticket"; only a pull request has a target branch.
 */
import type { Handler } from "./stream.mts";

const TICKET = "org.tangled.track.ticket";
const COMMENT = "org.tangled.feed.comment";
const PATCH = "org.tangled.review.patch";

/** Last known state per ticket, to tell a merge from an edit */
type State = Record<string, string>;

type Message = { title: string; message: string; url: string };

async function getJson(url: string): Promise<any> {
  const response = await fetch(url, { signal: AbortSignal.timeout(20_000) });
  if (response.status === 400 || response.status === 404) return undefined;
  if (!response.ok) throw new Error(`${url} returned ${response.status}`);
  return response.json();
}

function excerpt(text = ""): string {
  return text.length > 300 ? `${text.slice(0, 300).trimEnd()}…` : text;
}

const kindOf = (ticket: any) => (ticket.targetBranch === undefined ? "Issue" : "PR");

export function gotify(options: {
  knot: string;
  /** Gotify server */
  url: string;
  token: string;
  /** DIDs whose own actions are not worth a notification */
  ignore: string[];
}): Handler<State> {
  const { knot, url, token, ignore } = options;
  const handles = new Map<string, string>();
  const repoNames = new Map<string, string>();

  async function getRecord(repo: string, collection: string, rkey: string): Promise<any> {
    const query = new URLSearchParams({ repo, collection, rkey });
    return (await getJson(`${knot}/xrpc/com.atproto.repo.getRecord?${query}`))?.value;
  }

  /** Cached because the knot rate-limits; a rename shows after the daily restart. */
  async function repoName(did: string): Promise<string> {
    if (!repoNames.has(did)) {
      const manifest = await getRecord(did, "org.tangled.repo.manifest", "self");
      repoNames.set(did, manifest?.declaration?.name ?? did);
    }
    return repoNames.get(did)!;
  }

  /** The DID's handle. Only cosmetic, so a failed lookup falls back to the DID. */
  async function handleOf(did = "someone"): Promise<string> {
    if (!did.startsWith("did:plc:")) return did;
    if (!handles.has(did)) {
      const doc = await getJson(`https://plc.directory/${did}`).catch(() => undefined);
      const handle = doc?.alsoKnownAs?.[0]?.replace("at://", "");
      if (!handle) return did;
      handles.set(did, handle);
    }
    return handles.get(did)!;
  }

  async function send({ title, message, url: click }: Message): Promise<void> {
    const response = await fetch(`${url}/message`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-gotify-key": token },
      body: JSON.stringify({
        title,
        message: `${message}\n${click}`,
        priority: 4,
        extras: { "client::notification": { click: { url: click } } },
      }),
      signal: AbortSignal.timeout(20_000),
    });
    if (!response.ok) throw new Error(`Gotify returned ${response.status}`);
  }

  async function sendAbout(repo: string, rkey: string, ticket: any, what: string, text: string): Promise<void> {
    const kind = kindOf(ticket);
    await send({
      title: `${await repoName(repo)}: ${kind} #${rkey} ${what}`,
      message: [ticket.title?.text, text].filter(Boolean).join("\n"),
      // Tangled redirects the repo's DID to its owner and name
      url: `https://tangled.org/${repo}/${kind === "PR" ? "pulls" : "issues"}/${rkey}`,
    });
  }

  return {
    name: "gotify",
    async handle(event, state) {
      if (event.kind !== "record") return;
      const { repo, collection, rkey, action, record } = event;
      const actor = record?.["x-tngl-editor"];

      if (collection === TICKET) {
        const key = `${repo}/${rkey}`;
        if (action === "delete") {
          delete state[key];
          return;
        }
        if (!record) return;
        // the knot leaves the state off while a ticket is open
        const next = record.state ?? "open";
        // edits of tickets from before this handler existed count as open ones
        const previous = state[key] ?? "open";
        let what: string | undefined;
        if (action === "create") what = "opened";
        else if (next !== previous) {
          what = next === "open" ? "reopened" : next === "completed" && kindOf(record) === "PR" ? "merged" : "closed";
        }
        if (what && !ignore.includes(actor)) {
          await sendAbout(repo, rkey, record, `${what} by ${await handleOf(actor)}`, "");
        }
        state[key] = next;
        return;
      }

      if (collection === COMMENT && action === "create" && record && !ignore.includes(actor)) {
        // at://<repo>/<collection>/<rkey> of the ticket, or of one of its patches
        const [subjectRepo, subjectCollection, subjectKey] = (record.subject?.uri ?? "").replace("at://", "").split("/");
        if (subjectRepo !== repo) return;
        const ticketKey =
          subjectCollection === TICKET ? subjectKey
          : subjectCollection === PATCH ? (await getRecord(repo, PATCH, subjectKey))?.ticket
          : undefined;
        const ticket = ticketKey && (await getRecord(repo, TICKET, ticketKey));
        if (!ticket) return;
        await sendAbout(repo, ticketKey, ticket, `comment by ${await handleOf(actor)}`, excerpt(record.body?.text));
      }
    },
  };
}
