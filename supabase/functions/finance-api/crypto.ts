// Token encryption and access-key checks, using only Web Crypto.

const encoder = new TextEncoder();
const decoder = new TextDecoder();

const toBase64 = (b: Uint8Array) => btoa(String.fromCharCode(...b));
const fromBase64 = (s: string) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));

async function digest(text: string): Promise<Uint8Array<ArrayBuffer>> {
  return new Uint8Array(await crypto.subtle.digest("SHA-256", encoder.encode(text)));
}

export async function sha256Hex(text: string): Promise<string> {
  return Array.from(await digest(text), (b) => b.toString(16).padStart(2, "0")).join("");
}

/** Compares two secrets in constant time by comparing their hashes. */
export async function sameSecret(a: string, b: string): Promise<boolean> {
  const [x, y] = await Promise.all([digest(a), digest(b)]);
  let difference = 0;
  for (let i = 0; i < x.length; i++) difference |= x[i] ^ y[i];
  return difference === 0;
}

/** AES-256-GCM. `context` ties a value to its row, so it cannot be moved to another. */
export class Vault {
  private constructor(private key: CryptoKey) {}

  static async open(secret: string): Promise<Vault> {
    if (secret.length < 32) throw new Error("TOKEN_ENCRYPTION_KEY must be at least 32 characters");
    const raw = await digest("glidepath-token-v1:" + secret);
    return new Vault(await crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt", "decrypt"]));
  }

  async seal(text: string, context: string): Promise<string> {
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const data = await crypto.subtle.encrypt(
      { name: "AES-GCM", iv, additionalData: encoder.encode(context) },
      this.key,
      encoder.encode(text),
    );
    return `v1.${toBase64(iv)}.${toBase64(new Uint8Array(data))}`;
  }

  async unseal(sealed: string, context: string): Promise<string> {
    const [version, iv, data] = sealed.split(".");
    if (version !== "v1") throw new Error("Unknown token format");
    const text = await crypto.subtle.decrypt(
      { name: "AES-GCM", iv: fromBase64(iv), additionalData: encoder.encode(context) },
      this.key,
      fromBase64(data),
    );
    return decoder.decode(text);
  }
}
