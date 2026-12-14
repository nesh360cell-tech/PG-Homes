import { randomBytes } from "node:crypto";
import { decryptSecret, encryptSecret, parseEncryptionKey } from "./secret-box";

describe("secret-box", () => {
  const key = randomBytes(32);

  it("round-trips a secret", () => {
    const envelope = encryptSecret("s3cret-pass", key, "org1:EMAIL");
    expect(envelope).not.toBe("s3cret-pass");
    expect(decryptSecret(envelope, key, "org1:EMAIL")).toBe("s3cret-pass");
  });

  it("uses a fresh IV for every encryption", () => {
    expect(encryptSecret("x", key, "a")).not.toBe(encryptSecret("x", key, "a"));
  });

  it("refuses to decrypt under a different owner (AAD mismatch)", () => {
    const envelope = encryptSecret("x", key, "org1:EMAIL");
    expect(() => decryptSecret(envelope, key, "org2:EMAIL")).toThrow();
  });

  it("refuses to decrypt with the wrong key", () => {
    const envelope = encryptSecret("x", key, "a");
    expect(() => decryptSecret(envelope, randomBytes(32), "a")).toThrow();
  });

  it("detects tampering", () => {
    const parts = encryptSecret("hello", key, "a").split(".");
    parts[3] = Buffer.from("tampered").toString("base64url");
    expect(() => decryptSecret(parts.join("."), key, "a")).toThrow();
  });

  it("rejects unsupported envelopes", () => {
    expect(() => decryptSecret("v2.a.b.c", key, "a")).toThrow();
    expect(() => decryptSecret("garbage", key, "a")).toThrow();
  });

  it("parses hex and base64 keys and rejects bad ones", () => {
    expect(parseEncryptionKey(key.toString("hex"))?.equals(key)).toBe(true);
    expect(parseEncryptionKey(key.toString("base64"))?.equals(key)).toBe(true);
    expect(parseEncryptionKey("too-short")).toBe(null);
    expect(parseEncryptionKey(undefined)).toBe(null);
    expect(parseEncryptionKey("")).toBe(null);
  });
});
