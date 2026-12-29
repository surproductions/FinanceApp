// A small Plaid client. It never logs or returns request bodies, because they hold tokens.

export class PlaidError extends Error {
  constructor(readonly code: string, readonly displayMessage: string | null, readonly status: number) {
    super(code);
  }
}

export interface PlaidConfig {
  clientId: string;
  secret: string;
  environment: "sandbox" | "production";
  /** Overridden only by tests. */
  baseUrl?: string;
}

// deno-lint-ignore no-explicit-any
export type Json = any;

export class Plaid {
  constructor(private config: PlaidConfig) {}

  async call(path: string, body: Record<string, unknown> = {}): Promise<Json> {
    const base = this.config.baseUrl ?? `https://${this.config.environment}.plaid.com`;
    let response: Response;
    try {
      response = await fetch(base + path, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "plaid-client-id": this.config.clientId,
          "plaid-secret": this.config.secret,
          "plaid-version": "2020-09-14",
        },
        body: JSON.stringify(body),
        signal: AbortSignal.timeout(60_000),
      });
    } catch {
      throw new PlaidError("PLAID_UNREACHABLE", null, 0);
    }
    const data = await response.json().catch(() => ({}));
    if (!response.ok) {
      throw new PlaidError(data.error_code ?? "PLAID_ERROR", data.display_message ?? null, response.status);
    }
    return data;
  }
}
