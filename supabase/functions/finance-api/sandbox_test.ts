// End-to-end check against the real Plaid Sandbox. It creates only free Sandbox test
// connections and refuses to run with anything else.
//   PLAID_ENV=sandbox PLAID_CLIENT_ID=… PLAID_SECRET=… TEST_DATABASE_URL=… deno task sandbox
import { assert, assertEquals } from "@std/assert";
import { createApp } from "./app.ts";
import { type Json, Plaid } from "./plaid.ts";
import { freshDatabase } from "./test_db.ts";

const environment = Deno.env.get("PLAID_ENV");
if (environment !== "sandbox") throw new Error("Refusing to run: PLAID_ENV must be exactly 'sandbox'");
const credentials = { clientId: Deno.env.get("PLAID_CLIENT_ID")!, secret: Deno.env.get("PLAID_SECRET")!, environment } as const;
if (!credentials.clientId || !credentials.secret) throw new Error("Set PLAID_CLIENT_ID and PLAID_SECRET (Sandbox)");

const KEY = crypto.randomUUID() + crypto.randomUUID();
const TODAY = new Date().toISOString().slice(0, 10);
const plaid = new Plaid(credentials);

async function until<T>(what: string, read: () => Promise<T>, done: (value: T) => boolean): Promise<T> {
  const deadline = Date.now() + 90_000;
  while (true) {
    const value = await read();
    if (done(value)) return value;
    if (Date.now() > deadline) throw new Error("Timed out waiting for " + what);
    await new Promise((r) => setTimeout(r, 4_000));
  }
}

for (const kind of ["bank", "invest"] as const) {
  Deno.test({
    name: `Sandbox ${kind}: link, load, break, repair, disconnect`,
    async fn() {
      const db = await freshDatabase();
      // The stand-in answers only /link/token/get, which normally needs a person in the
      // browser sheet. Every other call goes to Plaid.
      let publicToken: string | null = null;
      const relay = Deno.serve({ port: 0, hostname: "127.0.0.1", onListen() {} }, async (r) => {
        const path = new URL(r.url).pathname;
        const body = await r.json();
        if (path === "/link/token/get") {
          const real = await plaid.call(path, body);
          assert(Array.isArray(real.link_sessions ?? []));
          return Response.json({
            link_sessions: [{
              finished_at: "now",
              results: { item_add_results: publicToken ? [{ public_token: publicToken, institution: { name: "First Platypus Bank" } }] : [] },
            }],
          });
        }
        try {
          return Response.json(await plaid.call(path, body));
        } catch (e) {
          return Response.json({ error_code: (e as Error).message }, { status: 400 });
        }
      });
      const app = await createApp({
        sql: db.sql, accessKey: KEY, encryptionKey: KEY, itemLimit: 10,
        plaid: { ...credentials, baseUrl: `http://127.0.0.1:${relay.addr.port}` },
      });
      const post = async (path: string, body: Json = {}) => {
        const r = await app(new Request("http://x/finance-api" + path, {
          method: "POST", headers: { authorization: "Bearer " + KEY }, body: JSON.stringify(body),
        }));
        const data = await r.json();
        assertEquals(r.status, 200, `${path}: ${JSON.stringify(data)}`);
        return data;
      };
      try {
        const link = await post("/link/start", { kind });
        assert(link.url.startsWith("https://secure.plaid.com/"), "no Hosted Link page");

        ({ public_token: publicToken } = await plaid.call("/sandbox/public_token/create", {
          institution_id: "ins_109508",
          initial_products: [kind === "bank" ? "transactions" : "investments"],
          options: kind === "bank" ? { override_username: "user_transactions_dynamic", override_password: "pass" } : {},
        }));
        assertEquals((await post("/link/finish", { session_id: link.session_id })).status, "connected");

        const loaded = await until("data", () => post("/sync", { today: TODAY }), (s: Json) =>
          s.connections[0].status === "ok" && s.transactions.length > 0);
        console.log(`${kind}: ${loaded.accounts.length} accounts, ${loaded.transactions.length} transactions`);
        const item_id = loaded.connections[0].id;

        const token = (await db.sql`select plaid_item_id from glidepath.items`)[0].plaid_item_id;
        assert(token);
        // Break the login the way a changed password would.
        const { access_token } = await capture(item_id);
        await plaid.call("/sandbox/item/reset_login", { access_token });
        const broken = await until("the login error", () => post("/sync", { today: TODAY }), (s: Json) =>
          s.connections[0].status === "login_required");
        assertEquals(broken.transactions.length, loaded.transactions.length);
        const repair = await post("/link/start", { item_id });
        assert(repair.url.startsWith("https://secure.plaid.com/"), "no update-mode page");

        await post("/disconnect", { item_id });
        assertEquals((await post("/snapshot")).connections, []);
      } finally {
        await relay.shutdown();
        await db.close();
      }

      async function capture(id: string): Promise<{ access_token: string }> {
        const { Vault } = await import("./crypto.ts");
        const [row] = await db.sql`select access_token_enc from glidepath.items where id = ${id}`;
        return { access_token: await (await Vault.open(KEY)).unseal(row.access_token_enc, id) };
      }
    },
  });
}
