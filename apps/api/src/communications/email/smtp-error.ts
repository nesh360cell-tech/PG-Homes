/** Maps SMTP/network failures to a short message that is safe to show an owner. */
export function describeSmtpError(error: unknown): string {
  const code = (error as { code?: unknown })?.code;
  const responseCode = (error as { responseCode?: unknown })?.responseCode;
  if (code === "EAUTH" || responseCode === 535) {
    return "The SMTP server rejected the username or password.";
  }

  if (
    code === "ETIMEDOUT" ||
    code === "ESOCKET" ||
    code === "ECONNECTION" ||
    code === "ECONNREFUSED" ||
    code === "ECONNRESET"
  ) {
    return "Could not connect to the SMTP server. Check the host, port and encryption setting.";
  }
  if (code === "EENVELOPE") {
    return "The SMTP server did not accept the sender or recipient address.";
  }
  return "The SMTP server could not send the email.";
}

export function classifySmtpError(error: unknown): {
  code: string;
  temporary: boolean;
} {
  const code = (error as { code?: unknown })?.code;
  const responseCode = (error as { responseCode?: unknown })?.responseCode;
  if (code === "EAUTH" || responseCode === 535) {
    return { code: "SMTP_AUTH_REJECTED", temporary: false };
  }
  if (code === "EENVELOPE" || responseCode === 550 || responseCode === 551) {
    return { code: "SMTP_RECIPIENT_REJECTED", temporary: false };
  }
  if (
    code === "ETIMEDOUT" ||
    code === "ESOCKET" ||
    code === "ECONNECTION" ||
    code === "ECONNREFUSED" ||
    code === "ECONNRESET" ||
    responseCode === 421 ||
    responseCode === 450 ||
    responseCode === 451 ||
    responseCode === 452 ||
    responseCode === 429
  ) {
    return { code: "SMTP_TEMPORARY", temporary: true };
  }
  return { code: "SMTP_SEND_FAILED", temporary: true };
}
