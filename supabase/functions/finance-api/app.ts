import type { Sql } from "postgres";
import { sameSecret, sha256Hex, Vault } from "./crypto.ts";
import { type Json, Plaid, type PlaidConfig, PlaidError } from "./plaid.ts";

export interface AppConfig {
  sql: Sql;
  accessKey: string;
  encryptionKey: string;
  plaid: PlaidConfig;
  /** https address registered in the Plaid Dashboard, for banks that open their own app. */
  redirectUri?: string;
  /** Production connections allowed. Plaid's Trial plan has 10 and never returns one. */
  itemLimit: number;
}

const COMPLETE_URI = "glidepath://link-complete";
const LINK_MINUTES = 30;
/** Plaid keeps finished session results for six hours. */
const RECOVERY_HOURS = 6;
const DAY_MS = 86_400_000;

/** The user has to sign in again before Plaid can continue. */
const NEEDS_LOGIN = new Set([
  "ITEM_LOGIN_REQUIRED", "ITEM_LOCKED", "INVALID_CREDENTIALS", "INVALID_MFA", "INVALID_UPDATED_USERNAME",
  "USER_SETUP_REQUIRED", "ACCESS_NOT_GRANTED", "NO_ACCOUNTS", "INSUFFICIENT_CREDENTIALS", "USER_INPUT_TIMEOUT",
]);
/** The connection is already gone at Plaid. */
const GONE = new Set(["ITEM_NOT_FOUND", "INVALID_ACCESS_TOKEN"]);

class HttpError extends Error {
  constructor(readonly status: number, readonly code: string, message: string) {
    super(message);
  }
}

interface Item {
  id: string;
  kind: "bank" | "invest";
  access_token_enc: string;
  cursor: string | null;
  created_at: Date;
}

interface Session {
  id: string;
  kind: "bank" | "invest";
  item_id: string | null;
  link_token_enc: string;
  exchanged: string[];
  created_at: Date;
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });

const cents = (value: number | null | undefined): number | null =>
  value === null || value === undefined ? null : Math.round(value * 100);

const errorCode = (e: unknown) => e instanceof PlaidError ? e.code : e instanceof Error ? e.name : "UNKNOWN";

export async function createApp(config: AppConfig): Promise<(request: Request) => Promise<Response>> {
  if (config.accessKey.length < 32) throw new Error("APP_ACCESS_KEY must be at least 32 characters");
  const { sql } = config;
  const environment = config.plaid.environment;
  const vault = await Vault.open(config.encryptionKey);
  const plaid = new Plaid(config.plaid);

  // --- Connecting ---------------------------------------------------------------------

  async function startLink(body: Json) {
    let item: Item | undefined;
    if (body.item_id !== undefined) {
      item = await findItem(body.item_id);
    } else {
      if (body.kind !== "bank" && body.kind !== "invest") {
        throw new HttpError(400, "BAD_KIND", "Choose a bank or an investment account.");
      }
      if (environment === "production" && await connectionsUsed() >= config.itemLimit) {
        throw new HttpError(409, "NO_CONNECTIONS_LEFT", `All ${config.itemLimit} Plaid connections have been used.`);
      }
    }
    const kind = item?.kind ?? body.kind;
    const request: Record<string, unknown> = {
      client_name: "Glidepath",
      language: "en",
      country_codes: ["US"],
      // One person uses this server, so a fixed id is enough and carries nothing personal.
      user: { client_user_id: "glidepath-owner" },
      hosted_link: {
        completion_redirect_uri: COMPLETE_URI,
        url_lifetime_seconds: LINK_MINUTES * 60,
        // Plaid requires redirect_uri when this is true. Without one, bank sign-in
        // stays in the browser sheet, which works but cannot hand off to a bank's app.
        is_mobile_app: Boolean(config.redirectUri),
      },
    };
    if (config.redirectUri) request.redirect_uri = config.redirectUri;
    if (item) {
      // Update mode: the same access token, and no products.
      request.access_token = await tokenOf(item);
      if (body.choose_accounts === true) request.update = { account_selection_enabled: true };
    } else if (kind === "bank") {
      request.products = ["transactions"];
      request.transactions = { days_requested: 730 };
    } else {
      request.products = ["investments"];
    }
    const link = await plaid.call("/link/token/create", request);
    if (!link.hosted_link_url) throw new HttpError(502, "NO_HOSTED_LINK", "Plaid did not return a sign-in page.");
    const id = crypto.randomUUID();
    await sql`insert into glidepath.link_sessions (id, environment, kind, item_id, link_token_enc)
      values (${id}, ${environment}, ${kind}, ${item?.id ?? null}, ${await vault.seal(link.link_token, id)})`;
    return { session_id: id, url: link.hosted_link_url };
  }

  /** Reads what happened in the browser from Plaid. Safe to call again and again. */
  async function finishLink(sessionId: unknown): Promise<{ status: string; message?: string }> {
    const id = uuid(sessionId);
    const [existing] = await sql<{ status: string }[]>`
      select status from glidepath.link_sessions where id = ${id} and environment = ${environment}`;
    if (!existing) throw new HttpError(404, "NO_SESSION", "That sign-in was not found.");
    if (["connected", "cancelled", "expired"].includes(existing.status)) return { status: existing.status };

    // Claim the session, so two calls at once cannot both exchange the same token.
    const [session] = await sql<Session[]>`
      update glidepath.link_sessions set status = 'working', claimed_at = now()
      where id = ${id} and (status = 'open' or (status = 'working' and claimed_at < now() - interval '90 seconds'))
      returning id, kind, item_id, link_token_enc, exchanged, created_at`;
    if (!session) return { status: "pending" };

    let outcome = "open";
    try {
      const result = await readSession(session);
      outcome = result.status === "pending" ? "open" : result.status;
      return result;
    } finally {
      await sql`update glidepath.link_sessions set status = ${outcome} where id = ${id}`;
    }
  }

  async function readSession(session: Session): Promise<{ status: string; message?: string }> {
    const link = await plaid.call("/link/token/get", {
      link_token: await vault.unseal(session.link_token_enc, session.id),
    });
    const attempts: Json[] = link.link_sessions ?? [];

    if (session.item_id) {
      if (!attempts.some((a) => a.finished_at)) return stillOpen(session);
      // The access token does not change in update mode. Ask Plaid whether it works again.
      const item = await findItem(session.item_id);
      const { item: state } = await plaid.call("/item/get", { access_token: await tokenOf(item) });
      if (state.error) return { status: "cancelled", message: "The bank still needs you to sign in." };
      await sql`update glidepath.items set status = 'loading', error_code = null where id = ${item.id}`;
      return { status: "connected" };
    }

    const added = new Map<string, Json>();
    for (const a of attempts) {
      for (const r of a.results?.item_add_results ?? []) if (r.public_token) added.set(r.public_token, r.institution);
      if (a.on_success?.public_token) added.set(a.on_success.public_token, a.on_success.metadata?.institution);
    }
    if (added.size === 0) {
      const finished = attempts.filter((a) => a.finished_at);
      if (finished.length === 0) return stillOpen(session);
      const exit = finished.at(-1).exit ?? finished.at(-1).on_exit;
      return { status: "cancelled", message: exit?.error?.display_message ?? undefined };
    }
    for (const [publicToken, institution] of added) await addItem(session, publicToken, institution);
    return { status: "connected" };
  }

  function stillOpen(session: Session) {
    const age = Date.now() - session.created_at.getTime();
    return { status: age > (LINK_MINUTES + 5) * 60_000 ? "expired" : "pending" };
  }

  async function addItem(session: Session, publicToken: string, institution: Json) {
    const hash = await sha256Hex(publicToken);
    if (session.exchanged.includes(hash)) return;
    const { access_token, item_id } = await plaid.call("/item/public_token/exchange", { public_token: publicToken });
    const id = crypto.randomUUID();
    const sealed = await vault.seal(access_token, id);
    // Losing this token would waste one of the ten connections, so try hard to save it.
    for (let attempt = 1;; attempt++) {
      try {
        await sql.begin(async (tx) => {
          await tx`insert into glidepath.items (id, plaid_item_id, environment, kind, institution_id, institution_name, access_token_enc)
            values (${id}, ${item_id}, ${environment}, ${session.kind}, ${institution?.institution_id ?? null},
              ${institution?.name ?? "Your bank"}, ${sealed})
            on conflict (plaid_item_id) do nothing`;
          await tx`update glidepath.link_sessions set exchanged = array_append(exchanged, ${hash}) where id = ${session.id}`;
        });
        return;
      } catch (e) {
        if (attempt === 5) throw e;
        await new Promise((r) => setTimeout(r, attempt * 400));
      }
    }
  }

  /** Picks up sign-ins that finished while the app was closed. */
  async function recoverSessions() {
    const open = await sql<{ id: string }[]>`
      select id from glidepath.link_sessions
      where environment = ${environment} and status in ('open', 'working')
        and created_at > now() - make_interval(hours => ${RECOVERY_HOURS})`;
    for (const { id } of open) {
      try {
        await finishLink(id);
      } catch (e) {
        console.error("recover session failed:", errorCode(e));
      }
    }
  }

  async function disconnect(body: Json) {
    const item = await findItem(body.item_id);
    try {
      await plaid.call("/item/remove", { access_token: await tokenOf(item) });
    } catch (e) {
      if (!(e instanceof PlaidError && GONE.has(e.code))) throw e;
    }
    await sql.begin(async (tx) => {
      await tx`delete from glidepath.transactions where item_id = ${item.id}`;
      await tx`delete from glidepath.accounts where item_id = ${item.id}`;
      await tx`update glidepath.items set access_token_enc = null, cursor = null, removed_at = now() where id = ${item.id}`;
    });
    return { status: "removed" };
  }

  // --- Syncing ------------------------------------------------------------------------

  async function sync(body: Json) {
    const today = calendarDay(body.today);
    await recoverSessions();
    const items = await sql<Item[]>`
      update glidepath.items set syncing_since = now()
      where environment = ${environment} and removed_at is null
        and (syncing_since is null or syncing_since < now() - interval '3 minutes')
      returning id, kind, access_token_enc, cursor, created_at`;
    await Promise.all(items.map((item) => syncItem(item, today)));
    return snapshot();
  }

  async function syncItem(item: Item, today: string) {
    try {
      const token = await tokenOf(item);
      const { item: state, status } = await plaid.call("/item/get", { access_token: token });
      if (state.error) throw new PlaidError(state.error.error_code, null, 400);
      const { accounts } = await plaid.call("/accounts/get", { access_token: token });
      await saveAccounts(item, accounts, today);
      const ready = item.kind === "bank" ? await syncTransactions(item, token) : await syncInvestments(item, token, today);
      const product = item.kind === "bank" ? status?.transactions : status?.investments;
      await sql`update glidepath.items set
          status = ${ready ? "ok" : "loading"}, error_code = null, syncing_since = null,
          institution_name = coalesce(${state.institution_name ?? null}, institution_name),
          last_updated = coalesce(${product?.last_successful_update ?? null}::timestamptz, last_updated, now()),
          consent_expires_at = ${state.consent_expiration_time ?? null}::timestamptz
        where id = ${item.id}`;
    } catch (e) {
      const code = errorCode(e);
      console.error("sync failed:", code);
      const status = NEEDS_LOGIN.has(code) ? "login_required" : "error";
      await sql`update glidepath.items set status = ${status}, error_code = ${code}, syncing_since = null where id = ${item.id}`;
    }
  }

  async function saveAccounts(item: Item, accounts: Json[], today: string) {
    await sql.begin(async (tx) => {
      for (const a of accounts) {
        const balance = cents(a.balances.current ?? a.balances.available) ?? 0;
        await tx`insert into glidepath.accounts
            (id, item_id, name, mask, type, subtype, current_cents, available_cents, limit_cents, updated_at)
          values (${a.account_id}, ${item.id}, ${a.name || a.official_name || "Account"}, ${a.mask ?? null}, ${a.type},
            ${a.subtype ?? null}, ${balance}, ${cents(a.balances.available)}, ${cents(a.balances.limit)}, now())
          on conflict (id) do update set name = excluded.name, mask = excluded.mask, type = excluded.type,
            subtype = excluded.subtype, current_cents = excluded.current_cents,
            available_cents = excluded.available_cents, limit_cents = excluded.limit_cents, updated_at = now()`;
        await tx`insert into glidepath.balance_history (account_id, day, balance_cents) values (${a.account_id}, ${today}, ${balance})
          on conflict (account_id, day) do update set balance_cents = excluded.balance_cents`;
      }
      // Accounts the user stopped sharing at the bank.
      await tx`delete from glidepath.accounts where item_id = ${item.id} and id <> all(${accounts.map((a) => a.account_id)}::text[])`;
    });
  }

  /** Returns false while Plaid is still collecting history. */
  async function syncTransactions(item: Item, token: string): Promise<boolean> {
    for (let attempt = 1;; attempt++) {
      try {
        return await syncTransactionPages(item, token);
      } catch (e) {
        // Data changed between pages. Plaid requires starting again from the first cursor.
        if (errorCode(e) !== "TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION" || attempt === 4) throw e;
      }
    }
  }

  async function syncTransactionPages(item: Item, token: string): Promise<boolean> {
    const upserts = new Map<string, Json>();
    const removed = new Set<string>();
    let cursor = item.cursor;
    let page: Json;
    do {
      page = await plaid.call("/transactions/sync", {
        access_token: token,
        count: 500,
        ...(cursor ? { cursor } : {}),
        options: { personal_finance_category_version: "v2" },
      });
      for (const t of [...page.added, ...page.modified]) {
        upserts.set(t.transaction_id, t);
        removed.delete(t.transaction_id);
      }
      for (const t of page.removed) {
        removed.add(t.transaction_id);
        upserts.delete(t.transaction_id);
      }
      cursor = page.next_cursor || cursor;
    } while (page.has_more);

    // Save the changes and the cursor together, so neither can be lost without the other.
    await sql.begin(async (tx) => {
      if (removed.size) await tx`delete from glidepath.transactions where id = any(${[...removed]}::text[])`;
      await saveRows(tx, [...upserts.values()].map((t) => ({
        id: t.transaction_id,
        item_id: item.id,
        account_id: t.account_id,
        // The day of the purchase, when the bank gives one, not the day it settled.
        day: t.authorized_date && t.amount > 0 ? t.authorized_date : t.date,
        amount_cents: -cents(t.amount)! || 0,
        name: t.name ?? t.merchant_name ?? "Transaction",
        merchant: t.merchant_name ?? null,
        category_primary: t.personal_finance_category?.primary ?? null,
        category_detailed: t.personal_finance_category?.detailed ?? null,
        pending: t.pending,
        pending_id: t.pending_transaction_id ?? null,
      })));
      await tx`update glidepath.items set cursor = ${cursor} where id = ${item.id}`;
    });
    return page.transactions_update_status === "HISTORICAL_UPDATE_COMPLETE";
  }

  async function syncInvestments(item: Item, token: string, today: string): Promise<boolean> {
    // History arrives in the background for the first days, so read all of it until then.
    const settled = Date.now() - item.created_at.getTime() > 2 * DAY_MS;
    const start = new Date(Date.parse(today) - (settled && item.cursor ? 60 : 729) * DAY_MS).toISOString().slice(0, 10);
    const rows: Json[] = [];
    const names = new Map<string, string>();
    try {
      for (let offset = 0;;) {
        const page = await plaid.call("/investments/transactions/get", {
          access_token: token, start_date: start, end_date: today, options: { count: 500, offset },
        });
        for (const s of page.securities) names.set(s.security_id, s.name ?? s.ticker_symbol);
        rows.push(...page.investment_transactions);
        offset += page.investment_transactions.length;
        if (page.investment_transactions.length === 0 || offset >= page.total_investment_transactions) break;
      }
    } catch (e) {
      if (errorCode(e) === "PRODUCT_NOT_READY") return false;
      throw e;
    }
    await sql.begin(async (tx) => {
      await tx`delete from glidepath.transactions where item_id = ${item.id} and day >= ${start}`;
      await saveRows(tx, rows.map((t) => ({
        id: t.investment_transaction_id,
        item_id: item.id,
        account_id: t.account_id,
        day: t.date,
        amount_cents: -cents(t.amount)! || 0,
        name: (t.security_id && names.get(t.security_id)) || t.name || "Investment activity",
        merchant: null,
        category_primary: "INVESTMENT",
        category_detailed: "INVESTMENT_" + String(t.type).toUpperCase(),
        pending: false,
        pending_id: null,
      })));
      await tx`update glidepath.items set cursor = 'read' where id = ${item.id}`;
    });
    return true;
  }

  // deno-lint-ignore no-explicit-any
  async function saveRows(tx: any, rows: Record<string, unknown>[]) {
    for (let i = 0; i < rows.length; i += 500) {
      await tx`insert into glidepath.transactions ${tx(rows.slice(i, i + 500))}
        on conflict (id) do update set account_id = excluded.account_id, day = excluded.day,
          amount_cents = excluded.amount_cents, name = excluded.name, merchant = excluded.merchant,
          category_primary = excluded.category_primary, category_detailed = excluded.category_detailed,
          pending = excluded.pending, pending_id = excluded.pending_id`;
    }
  }

  // --- Reading ------------------------------------------------------------------------

  async function snapshot() {
    const [connections, accounts, transactions, history, used] = await Promise.all([
      sql`select id, institution_name as institution, kind, status, error_code, last_updated, consent_expires_at
        from glidepath.items where environment = ${environment} and removed_at is null order by created_at`,
      sql`select a.id, a.item_id, i.institution_name as institution, a.name, a.mask, a.type, a.subtype,
          a.current_cents::float8 as balance, a.available_cents::float8 as available,
          a.limit_cents::float8 as credit_limit, coalesce(i.last_updated, a.updated_at) as updated_at
        from glidepath.accounts a join glidepath.items i on i.id = a.item_id
        where i.environment = ${environment} and i.removed_at is null order by i.created_at, a.name, a.id`,
      sql`select t.id, t.account_id, t.day::text as day, t.amount_cents::float8 as amount, t.name, t.merchant,
          t.category_primary as primary, t.category_detailed as detailed, t.pending, t.pending_id
        from glidepath.transactions t join glidepath.accounts a on a.id = t.account_id
          join glidepath.items i on i.id = t.item_id
        where i.environment = ${environment} and i.removed_at is null order by t.day desc, t.id`,
      sql`select h.account_id, h.day::text as day, h.balance_cents::float8 as balance
        from glidepath.balance_history h join glidepath.accounts a on a.id = h.account_id
          join glidepath.items i on i.id = a.item_id
        where i.environment = ${environment} and i.removed_at is null order by h.day`,
      connectionsUsed(),
    ]);
    return {
      environment, connections, accounts, transactions, history,
      connections_used: used,
      connections_limit: environment === "production" ? config.itemLimit : null,
    };
  }

  /** Includes disconnected ones, because the Trial plan counts them forever. */
  async function connectionsUsed(): Promise<number> {
    const [row] = await sql<{ n: number }[]>`
      select count(*)::int as n from glidepath.items where environment = ${environment}`;
    return row.n;
  }

  async function findItem(id: unknown): Promise<Item> {
    const [item] = await sql<Item[]>`
      select id, kind, access_token_enc, cursor, created_at from glidepath.items
      where id = ${uuid(id)} and environment = ${environment} and removed_at is null`;
    if (!item) throw new HttpError(404, "NO_CONNECTION", "That connection was not found.");
    return item;
  }

  const tokenOf = (item: Item) => vault.unseal(item.access_token_enc, item.id);

  // --- Requests -----------------------------------------------------------------------

  return async (request) => {
    const path = new URL(request.url).pathname.replace(/^\/functions\/v1/, "").replace(/^\/finance-api/, "") || "/";

    // The one address that needs no key. A bank's app opens it, it holds no data, and all
    // it does is bring Glidepath to the front.
    if (request.method === "GET" && path === "/oauth-return") {
      return new Response(null, { status: 302, headers: { location: "glidepath://oauth-return" } });
    }

    const header = request.headers.get("authorization") ?? "";
    const key = header.startsWith("Bearer ") ? header.slice(7) : "";
    if (!key || !(await sameSecret(key, config.accessKey))) {
      return json({ error: { code: "UNAUTHORIZED", message: "The access key is not right." } }, 401);
    }
    if (request.method !== "POST") return json({ error: { code: "NOT_FOUND", message: "Not found." } }, 404);

    try {
      const text = await request.text();
      if (text.length > 10_000) throw new HttpError(413, "TOO_LARGE", "The request is too large.");
      const body = parse(text);
      switch (path) {
        case "/status":
          return json({ environment, connections_used: await connectionsUsed() });
        case "/link/start":
          return json(await startLink(body));
        case "/link/finish":
          return json(await finishLink(body.session_id));
        case "/sync":
          return json(await sync(body));
        case "/snapshot":
          return json(await snapshot());
        case "/disconnect":
          return json(await disconnect(body));
        default:
          throw new HttpError(404, "NOT_FOUND", "Not found.");
      }
    } catch (e) {
      if (e instanceof HttpError) return json({ error: { code: e.code, message: e.message } }, e.status);
      console.error("request failed:", path, errorCode(e));
      if (e instanceof PlaidError) {
        return json({ error: { code: e.code, message: e.displayMessage ?? "Plaid could not do that right now." } }, 502);
      }
      return json({ error: { code: "SERVER_ERROR", message: "Something went wrong on the server." } }, 500);
    }
  };
}

function parse(text: string): Json {
  if (!text) return {};
  try {
    const value = JSON.parse(text);
    if (value && typeof value === "object" && !Array.isArray(value)) return value;
  } catch { /* handled below */ }
  throw new HttpError(400, "BAD_JSON", "The request was not valid.");
}

function uuid(value: unknown): string {
  if (typeof value === "string" && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(value)) return value;
  throw new HttpError(400, "BAD_ID", "The request was not valid.");
}

/** The phone's date, so balances are filed under the user's day and not the server's. */
function calendarDay(value: unknown): string {
  if (typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value)) {
    const time = Date.parse(value + "T12:00:00Z");
    if (Math.abs(time - Date.now()) < 2 * DAY_MS) return value;
  }
  return new Date().toISOString().slice(0, 10);
}
