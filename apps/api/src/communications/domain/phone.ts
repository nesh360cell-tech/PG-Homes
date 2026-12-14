/**
 * Normalises a stored phone string to E.164 (e.g. +919876543210).
 * Returns null when the number cannot be trusted for a WhatsApp send.
 */
export function normalizeToE164(
  raw: string | null | undefined,
  defaultCountryCode = "91",
): string | null {
  if (!raw) return null;
  let value = raw.trim().replace(/[\s().-]/g, "");
  if (value.startsWith("00")) value = `+${value.slice(2)}`;
  if (value.startsWith("+")) {
    const digits = value.slice(1);
    return /^[1-9]\d{7,14}$/.test(digits) ? `+${digits}` : null;
  }
  if (!/^\d+$/.test(value)) return null;
  if (value.startsWith("0")) value = value.slice(1);
  if (defaultCountryCode === "91") {
    if (/^[6-9]\d{9}$/.test(value)) return `+91${value}`;
    if (/^91[6-9]\d{9}$/.test(value)) return `+${value}`;
    return null;
  }
  const full = `${defaultCountryCode}${value}`;
  return /^[1-9]\d{7,14}$/.test(full) ? `+${full}` : null;
}

/** WhatsApp Cloud API expects digits only (no leading +). */
export function toWhatsAppRecipient(e164: string): string {
  return e164.replace(/^\+/, "");
}
