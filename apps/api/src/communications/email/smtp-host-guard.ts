import { lookup as dnsLookup } from "node:dns/promises";
import { isIP } from "node:net";

export class SmtpHostRejectedError extends Error {}

export type HostLookup = (
  host: string,
) => Promise<Array<{ address: string; family: number }>>;

const defaultLookup: HostLookup = (host) => dnsLookup(host, { all: true });

function isPrivateV4(address: string): boolean {
  const [a, b] = address.split(".").map(Number);
  return (
    a === 0 ||
    a === 10 ||
    a === 127 ||
    (a === 100 && b >= 64 && b <= 127) ||
    (a === 169 && b === 254) ||
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && b === 168) ||
    (a === 192 && b === 0) ||
    (a === 198 && (b === 18 || b === 19)) ||
    a >= 224
  );
}

function isPrivateV6(address: string): boolean {
  const value = address.toLowerCase();
  if (value === "::" || value === "::1") return true;
  const mapped = value.match(/^::ffff:(\d+\.\d+\.\d+\.\d+)$/);
  if (mapped) return isPrivateV4(mapped[1]);
  if (value.startsWith("::ffff:")) return true;
  const first = parseInt(value.split(":")[0] || "0", 16);
  return (
    (first & 0xfe00) === 0xfc00 ||
    (first & 0xffc0) === 0xfe80 ||
    (first & 0xff00) === 0xff00
  );
}

export function isPrivateAddress(address: string): boolean {
  const family = isIP(address);
  if (family === 4) return isPrivateV4(address);
  if (family === 6) return isPrivateV6(address);
  return true;
}

/**
 * The SMTP host is owner-supplied, so the server must not be steerable at
 * internal addresses (SSRF). Returns the vetted IP; callers connect to that IP
 * (with TLS servername set to the host name) so DNS cannot change in between.
 */
export async function resolvePublicSmtpHost(
  host: string,
  options: { allowPrivate?: boolean; lookup?: HostLookup } = {},
): Promise<{ address: string; family: number }> {
  const name = host.trim().toLowerCase();
  if (!name) throw new SmtpHostRejectedError("SMTP host is required");
  const allowPrivate = options.allowPrivate ?? false;
  const family = isIP(name);
  const records = family
    ? [{ address: name, family }]
    : await (options.lookup ?? defaultLookup)(name).catch(() => []);
  if (records.length === 0) {
    throw new SmtpHostRejectedError("The SMTP host name could not be resolved");
  }
  if (!allowPrivate && records.some((r) => isPrivateAddress(r.address))) {
    throw new SmtpHostRejectedError(
      "The SMTP host must be a public mail server address",
    );
  }
  return records[0];
}
