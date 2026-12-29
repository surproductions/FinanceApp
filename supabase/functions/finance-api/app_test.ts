// Runs the real function against a real Postgres and a stand-in for Plaid.
import { assert, assertEquals, assertNotEquals, assertRejects } from "@std/assert";
import { createApp } from "./app.ts";
import { Vault } from "./crypto.ts";
import type { Json } from "./plaid.ts";
import { freshDatabase } from "./test_db.ts";

const KEY = "test-access-key-that-is-long-enough-000";
const TODAY = new Date().toISOString().slice(0, 10);

class FakePlaid {
  calls: { path: string; body: Json }[] = [];
  sessions: Json[] = [];
  itemError: string | null = null;
  pages: Json[] = [];
  fail: Record<string, string[]> = {};
  accounts: Json[] = [
    account("chk", "depository", "checking", 1234.56, 1200.1),
    account("card", "credit", "credit card", 410.05, null),
  ];
  investments: Json[] = [];
  exchanges = 0;
  private server: Deno.HttpServer<Deno.NetAddr>;

  constructor() {
    this.server = Deno.serve({ port: 0, hostname: "127.0.0.1", onListen() {} }, async (r) => {
      const path = new URL(r.url).pathname;
      const body = await r.json();
      if (r.headers.get("plaid-secret") !== "plaid-secret") return Response.json({ error_code: "INVALID_API_KEYS" }, { status: 400 });
      this.calls.push({ path, body });
      const failure = this.fail[path]?.shift();
      if (failure) return Response.json({ error_code: failure, display_message: null }, { status: 400 });
      return Response.json(this.answer(path, body));
    });
  }
  get url() {
    return `http://127.0.0.1:${this.server.addr.port}`;
  }
  count(path: string) {
    return this.calls.filter((c) => c.path === path).length;
  }
  last(path: string) {
    return this.calls.findLast((c) => c.path === path)!.body;
  }
  close() {
    return this.server.shutdown();
  }
  success(token = "public-1", name = "Harbor Bank") {
    this.sessions = [{
      finished_at: "2026-01-01T00:00:00Z",
      results: { item_add_results: [{ public_token: token, institution: { institution_id: "ins_1", name } }] },
    }];
  }
  private answer(path: string, body: Json): Json {
    switch (path) {
      case "/link/token/create":
        return { link_token: "link-secret-token", hosted_link_url: "https://secure.plaid.com/hl/abc" };
      case "/link/token/get":
        return { link_sessions: this.sessions };
      case "/item/public_token/exchange":
        this.exchanges++;
        return { access_token: "access-secret-" + body.public_token, item_id: "item-" + body.public_token };
      case "/item/get":
        return {
          item: { error: this.itemError ? { error_code: this.itemError } : null, institution_name: "Harbor Bank", consent_expiration_time: null },
          status: { transactions: { last_successful_update: "2026-01-02T03:04:05Z" } },
        };
      case "/accounts/get":
        return { accounts: this.accounts };
      case "/transactions/sync":
        return this.pages.shift() ?? page([], { next_cursor: body.cursor ?? "" });
      case "/investments/transactions/get": {
        const { offset } = body.options;
        return {
          investment_transactions: this.investments.slice(offset, offset + 2),
          securities: [{ security_id: "sec", name: "Total Market Fund" }],
          total_investment_transactions: this.investments.length,
        };
      }
      default:
        return {};
    }
  }
}

function account(id: string, type: string, subtype: string, current: number | null, available: number | null) {
  return { account_id: id, name: id, mask: "0001", type, subtype, balances: { current, available, limit: null } };
}
function txn(id: string, amount: number, extra: Json = {}) {
  return {
    transaction_id: id, account_id: "chk", amount, date: TODAY, authorized_date: null, name: id.toUpperCase(), merchant_name: null,
    pending: false, pending_transaction_id: null,
    personal_finance_category: { primary: "TRAVEL", detailed: "TRAVEL_FLIGHTS" }, ...extra,
  };
}
function page(added: Json[], extra: Json = {}) {
  return { added, modified: [], removed: [], next_cursor: "c1", has_more: false, transactions_update_status: "HISTORICAL_UPDATE_COMPLETE", ...extra };
}

async function setup(options: { environment?: "sandbox" | "production"; redirectUri?: string; itemLimit?: number } = {}) {
  const db = await freshDatabase();
  const plaid = new FakePlaid();
  const app = await createApp({
    sql: db.sql,
    accessKey: KEY,
    encryptionKey: "test-encryption-key-that-is-long-enough",
    plaid: { clientId: "client", secret: "plaid-secret", environment: options.environment ?? "sandbox", baseUrl: plaid.url },
    redirectUri: options.redirectUri,
    itemLimit: options.itemLimit ?? 10,
  });
  const post = async (path: string, body: Json = {}, key: string | null = KEY) => {
    const response = await app(
      new Request("https://x.supabase.co/finance-api" + path, {
        method: "POST",
        headers: key ? { authorization: "Bearer " + key } : {},
        body: JSON.stringify(body),
      }),
    );
    return { status: response.status, body: await response.json() };
  };
  const connect = async (kind = "bank", token = "public-1") => {
    const { body } = await post("/link/start", { kind });
    plaid.success(token);
    assertEquals((await post("/link/finish", { session_id: body.session_id })).body.status, "connected");
    return body.session_id as string;
  };
  return { db, sql: db.sql, plaid, app, post, connect };
}
type Context = Awaited<ReturnType<typeof setup>>;

function test(name: string, run: (c: Context) => Promise<void>, options: Parameters<typeof setup>[0] = {}) {
  Deno.test(name, async () => {
    const c = await setup(options);
    const errors: string[] = [];
    const original = console.error;
    console.error = (...args: unknown[]) => errors.push(args.join(" "));
    try {
      await run(c);
      for (const line of errors) assert(!/secret|access-|public-/.test(line), "logged a secret: " + line);
    } finally {
      console.error = original;
      await c.plaid.close();
      await c.db.close();
    }
  });
}

test("every call needs the key", async ({ post, app, plaid }) => {
  for (const path of ["/status", "/link/start", "/link/finish", "/sync", "/snapshot", "/disconnect", "/nope"]) {
    assertEquals((await post(path, {}, null)).status, 401);
    assertEquals((await post(path, {}, KEY.slice(0, -1))).status, 401);
    assertEquals((await post(path, {}, "Bearer")).status, 401);
  }
  assertEquals((await app(new Request("https://x/finance-api/snapshot"))).status, 401);
  assertEquals(plaid.calls.length, 0);
  assertEquals((await post("/status")).body, { environment: "sandbox", connections_used: 0 });
  assertEquals((await post("/nope")).status, 404);
});

test("the bank return address only opens the app", async ({ app }) => {
  const r = await app(new Request("https://x/finance-api/oauth-return?oauth_state_id=1"));
  assertEquals([r.status, r.headers.get("location")], [302, "glidepath://oauth-return"]);
});

test("tables are closed to the public roles", async ({ sql }) => {
  for (const role of ["anon", "authenticated"]) {
    for (const table of ["items", "accounts", "transactions", "balance_history", "link_sessions"]) {
      await assertRejects(
        () => sql.begin(async (tx) => {
          await tx.unsafe(`set local role ${role}`);
          await tx.unsafe(`select * from glidepath.${table}`);
        }),
        Error,
        "permission denied",
      );
    }
  }
  const open = await sql`select relname from pg_class c join pg_namespace n on n.oid = relnamespace
    where nspname = 'glidepath' and relkind = 'r' and not relrowsecurity`;
  assertEquals(open.length, 0);
});

test("bank link request follows the Hosted Link docs", async ({ post, plaid }) => {
  const { body } = await post("/link/start", { kind: "bank" });
  assertEquals(body.url, "https://secure.plaid.com/hl/abc");
  assert(!JSON.stringify(body).includes("link-secret"));
  const sent = plaid.last("/link/token/create");
  assertEquals(sent.products, ["transactions"]);
  assertEquals(sent.transactions.days_requested, 730);
  assertEquals(sent.hosted_link.completion_redirect_uri, "glidepath://link-complete");
  assertEquals(sent.hosted_link.is_mobile_app, false);
  assertEquals(sent.redirect_uri, undefined);
  await post("/link/start", { kind: "invest" });
  assertEquals(plaid.last("/link/token/create").products, ["investments"]);
  assertEquals((await post("/link/start", { kind: "other" })).status, 400);
});

test("mobile mode is used once an https return address is set", async ({ post, plaid }) => {
  await post("/link/start", { kind: "bank" });
  const sent = plaid.last("/link/token/create");
  assertEquals([sent.hosted_link.is_mobile_app, sent.redirect_uri], [true, "https://x/finance-api/oauth-return"]);
}, { redirectUri: "https://x/finance-api/oauth-return" });

test("connecting stores the token encrypted and only once", async ({ post, plaid, sql, connect }) => {
  const id = await connect();
  const again = await Promise.all([1, 2, 3].map(() => post("/link/finish", { session_id: id })));
  assertEquals(again.map((r) => r.body.status), ["connected", "connected", "connected"]);
  assertEquals(plaid.exchanges, 1);
  const [row] = await sql`select * from glidepath.items`;
  assert(!JSON.stringify(row).includes("access-secret"));
  const [session] = await sql`select * from glidepath.link_sessions`;
  assert(!JSON.stringify(session).includes("link-secret"));
  assertEquals((await post("/status")).body.connections_used, 1);
});

test("two finish calls at once exchange once", async ({ post, plaid }) => {
  const { body } = await post("/link/start", { kind: "bank" });
  plaid.success();
  await Promise.all([1, 2, 3, 4].map(() => post("/link/finish", { session_id: body.session_id })));
  assertEquals(plaid.exchanges, 1);
});

test("closing the browser is pending, leaving is cancelled", async ({ post, plaid }) => {
  const a = (await post("/link/start", { kind: "bank" })).body.session_id;
  assertEquals((await post("/link/finish", { session_id: a })).body.status, "pending");
  plaid.sessions = [{ started_at: "x", finished_at: null }];
  assertEquals((await post("/link/finish", { session_id: a })).body.status, "pending");
  plaid.sessions = [{ finished_at: "x", exit: { error: { display_message: "Bank is down" } } }];
  assertEquals((await post("/link/finish", { session_id: a })).body, { status: "cancelled", message: "Bank is down" });
  assertEquals((await post("/link/finish", { session_id: crypto.randomUUID() })).status, 404);
  assertEquals((await post("/link/finish", { session_id: "x' or 1=1" })).status, 400);
});

test("a sign-in finished while the app was closed is picked up by sync", async ({ post, plaid }) => {
  await post("/link/start", { kind: "bank" });
  plaid.success();
  const { body } = await post("/sync", { today: TODAY });
  assertEquals(body.connections.length, 1);
});

test("a failed exchange can be tried again", async ({ post, plaid }) => {
  const { body } = await post("/link/start", { kind: "bank" });
  plaid.success();
  plaid.fail["/item/public_token/exchange"] = ["INTERNAL_SERVER_ERROR"];
  assertEquals((await post("/link/finish", { session_id: body.session_id })).status, 502);
  assertEquals((await post("/link/finish", { session_id: body.session_id })).body.status, "connected");
});

test("sync flips signs, keeps cents exact and records the day's balance", async ({ post, plaid, connect }) => {
  await connect();
  plaid.pages = [
    page([txn("a", 12.34), txn("pay", -2148.36)], { has_more: true, next_cursor: "c1", transactions_update_status: "INITIAL_UPDATE_COMPLETE" }),
    page([txn("b", 0.1 + 0.2)], { next_cursor: "c2" }),
  ];
  const { body } = await post("/sync", { today: TODAY });
  assertEquals(Object.fromEntries(body.transactions.map((t: Json) => [t.id, t.amount])), { a: -1234, b: -30, pay: 214836 });
  assertEquals(body.connections[0].status, "ok");
  assertEquals(new Date(body.connections[0].last_updated).toISOString(), "2026-01-02T03:04:05.000Z");
  assertEquals(body.accounts.map((a: Json) => [a.id, a.balance, a.available]), [["card", 41005, null], ["chk", 123456, 120010]]);
  assertEquals(body.history.length, 2);
  await post("/sync", { today: TODAY });
  assertEquals(plaid.last("/transactions/sync").cursor, "c2");
});

test("pending transactions are replaced when they post", async ({ post, plaid, connect }) => {
  await connect();
  plaid.pages = [page([txn("p", 5, { pending: true })])];
  await post("/sync", { today: TODAY });
  plaid.pages = [page([txn("posted", 6, { pending_transaction_id: "p" })], { removed: [{ transaction_id: "p" }], next_cursor: "c2" })];
  const { body } = await post("/sync", { today: TODAY });
  assertEquals(body.transactions.map((t: Json) => [t.id, t.pending_id, t.amount]), [["posted", "p", -600]]);
});

test("a change between pages restarts from the first cursor", async ({ post, plaid, connect }) => {
  await connect();
  plaid.pages = [page([txn("a", 1)], { has_more: true, next_cursor: "mid" }), page([txn("a", 2)])];
  // The first request succeeds and the second fails.
  const original = plaid.pages.shift.bind(plaid.pages);
  let n = 0;
  plaid.pages.shift = () => {
    if (++n === 1) plaid.fail["/transactions/sync"] = ["TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION"];
    return original();
  };
  const { body } = await post("/sync", { today: TODAY });
  assertEquals(plaid.calls.filter((c) => c.path === "/transactions/sync").map((c) => c.body.cursor), [undefined, "mid", undefined]);
  assertEquals(body.transactions.map((t: Json) => t.amount), [-200]);
});

test("a new link shows as loading until Plaid has the history", async ({ post, plaid, connect }) => {
  await connect();
  plaid.pages = [page([], { next_cursor: "", transactions_update_status: "NOT_READY" })];
  const first = (await post("/sync", { today: TODAY })).body;
  assertEquals([first.connections[0].status, first.accounts.length, first.transactions.length], ["loading", 2, 0]);
  plaid.pages = [page([txn("a", 1)])];
  assertEquals((await post("/sync", { today: TODAY })).body.connections[0].status, "ok");
  assertEquals(plaid.last("/transactions/sync").cursor, undefined, "an empty cursor is never saved");
});

test("re-login: flagged, repaired in update mode, same token", async ({ post, plaid, connect }) => {
  await connect();
  plaid.pages = [page([txn("a", 1)])];
  await post("/sync", { today: TODAY });
  plaid.itemError = "ITEM_LOGIN_REQUIRED";
  let { body } = await post("/sync", { today: TODAY });
  assertEquals(body.connections[0].status, "login_required");
  assertEquals(body.transactions.length, 1, "old data stays");
  const item_id = body.connections[0].id;
  const link = (await post("/link/start", { item_id })).body;
  const sent = plaid.last("/link/token/create");
  assertEquals([sent.access_token, sent.products, sent.transactions], ["access-secret-public-1", undefined, undefined]);
  plaid.sessions = [{ finished_at: "x", exit: null }];
  plaid.itemError = null;
  assertEquals((await post("/link/finish", { session_id: link.session_id })).body.status, "connected");
  assertEquals(plaid.exchanges, 1);
  ({ body } = await post("/sync", { today: TODAY }));
  assertEquals(body.connections.map((c: Json) => c.status), ["ok"]);
  await post("/link/start", { item_id, choose_accounts: true });
  assertEquals(plaid.last("/link/token/create").update, { account_selection_enabled: true });
});

test("one broken bank does not stop the others", async ({ post, plaid, connect }) => {
  await connect("bank", "public-1");
  await connect("bank", "public-2");
  plaid.fail["/item/get"] = ["INSTITUTION_DOWN"];
  const { body } = await post("/sync", { today: TODAY });
  assertEquals(body.connections.map((c: Json) => c.status).sort(), ["error", "ok"]);
});

test("disconnect removes data, keeps the count", async ({ post, plaid, sql, connect }) => {
  await connect();
  plaid.pages = [page([txn("a", 1)])];
  const { body } = await post("/sync", { today: TODAY });
  assertEquals((await post("/disconnect", { item_id: body.connections[0].id })).body.status, "removed");
  assertEquals(plaid.last("/item/remove").access_token, "access-secret-public-1");
  const after = (await post("/snapshot")).body;
  assertEquals([after.connections, after.accounts, after.transactions, after.history, after.connections_used], [[], [], [], [], 1]);
  assertEquals((await sql`select access_token_enc from glidepath.items`)[0].access_token_enc, null);
});

test("a failed disconnect keeps the token, an already-removed one succeeds", async ({ post, plaid, connect }) => {
  await connect();
  const id = (await post("/snapshot")).body.connections[0].id;
  plaid.fail["/item/remove"] = ["INTERNAL_SERVER_ERROR", "ITEM_NOT_FOUND"];
  assertEquals((await post("/disconnect", { item_id: id })).status, 502);
  assertEquals((await post("/snapshot")).body.connections.length, 1);
  assertEquals((await post("/disconnect", { item_id: id })).status, 200);
});

test("production stops at the limit, counting removed ones", async ({ post, plaid, connect }) => {
  await connect("bank", "public-1");
  await connect("bank", "public-2");
  await post("/disconnect", { item_id: (await post("/snapshot")).body.connections[0].id });
  const creates = plaid.count("/link/token/create");
  const refused = await post("/link/start", { kind: "bank" });
  assertEquals([refused.status, refused.body.error.code], [409, "NO_CONNECTIONS_LEFT"]);
  assertEquals(plaid.count("/link/token/create"), creates);
  const left = (await post("/snapshot")).body;
  assertEquals([left.connections_used, left.connections_limit], [2, 2]);
  assertEquals((await post("/link/start", { item_id: left.connections[0].id })).status, 200, "repairs are free");
}, { environment: "production", itemLimit: 2 });

test("investments: pages, names, signs and not-ready", async ({ post, plaid, connect }) => {
  await connect("invest");
  plaid.accounts = [account("ira", "investment", "ira", 31204.19, null)];
  const t = (id: string, amount: number, type: string, security_id: string | null = null) => ({
    investment_transaction_id: id, account_id: "ira", amount, date: TODAY, name: id, type, security_id,
  });
  plaid.investments = [t("buy", 200, "buy", "sec"), t("dep", -200, "cash"), t("div", -3.21, "cash")];
  plaid.fail["/investments/transactions/get"] = ["PRODUCT_NOT_READY"];
  assertEquals((await post("/sync", { today: TODAY })).body.connections[0].status, "loading");
  const { body } = await post("/sync", { today: TODAY });
  assertEquals(body.connections[0].status, "ok");
  assertEquals(
    body.transactions.map((x: Json) => [x.id, x.name, x.amount, x.detailed]),
    [["buy", "Total Market Fund", -20000, "INVESTMENT_BUY"], ["dep", "dep", 20000, "INVESTMENT_CASH"], ["div", "div", 321, "INVESTMENT_CASH"]],
  );
});

test("accounts the user stops sharing go away", async ({ post, plaid, connect }) => {
  await connect();
  await post("/sync", { today: TODAY });
  plaid.accounts = plaid.accounts.slice(0, 1);
  assertEquals((await post("/sync", { today: TODAY })).body.accounts.map((a: Json) => a.id), ["chk"]);
});

Deno.test("encryption", async () => {
  const vault = await Vault.open("k".repeat(32));
  const sealed = await vault.seal("access-token", "row-1");
  assertEquals(await vault.unseal(sealed, "row-1"), "access-token");
  assertNotEquals(await vault.seal("access-token", "row-1"), sealed);
  await assertRejects(() => vault.unseal(sealed, "row-2"));
  await assertRejects(async () => (await Vault.open("j".repeat(32))).unseal(sealed, "row-1"));
  await assertRejects(() => Vault.open("short"));
});
