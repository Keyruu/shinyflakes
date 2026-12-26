import { vi } from "vitest";

export interface MockRequest {
  method: string;
  params: URLSearchParams;
  auth: string | null;
  init?: RequestInit;
  url: string;
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

export const notFound = () => json({ error: "RepoNotFound", message: "repository not found on this knot" }, 404);

/** Stubs fetch with a tiny knot: `routes` answers by XRPC method name. */
export function mockKnot(routes: Record<string, (req: MockRequest) => Response | unknown>) {
  const calls: MockRequest[] = [];
  const fetchMock = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = new URL(String(input), "https://knot.keyruu.de");
    const method = url.pathname.replace(/^\/xrpc\//, "");
    const headers = new Headers(init?.headers);
    const req = { method, params: url.searchParams, auth: headers.get("authorization"), init, url: url.href };
    calls.push(req);
    const route = routes[method];
    if (!route) return json({ error: "MethodNotImplemented" }, 404);
    const out = route(req);
    return out instanceof Response ? out : json(out);
  });
  vi.stubGlobal("fetch", fetchMock);
  return { calls, fetchMock };
}
