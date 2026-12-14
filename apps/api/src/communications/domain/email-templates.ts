export interface RenderedEmail {
  subject: string;
  text: string;
  html: string;
}

export interface WelcomeEmailInput {
  tenantName: string;
  propertyName: string;
  roomName: string;
  bedName: string;
  moveInDate: string;
  expectedMoveOutDate?: string | null;
  businessName: string;
}

export interface RentEmailInput {
  tenantName: string;
  propertyName: string;
  invoiceNumber: string;
  rentAmount: string;
  outstandingAmount: string;
  dueDate: string;
  businessName: string;
  /** Plain-text instructions (UPI / bank details) shown until online payment exists. */
  paymentInstructions?: string | null;
  /** Added in the Razorpay phase. Only https links are rendered. */
  paymentLink?: string | null;
}

export function escapeHtml(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function headerSafe(value: string): string {
  return value.replace(/[\r\n]+/g, " ").trim();
}

function safeHttpsUrl(value: string | null | undefined): string | null {
  if (!value) return null;
  try {
    const url = new URL(value);
    return url.protocol === "https:" ? url.toString() : null;
  } catch {
    return null;
  }
}

function row(label: string, value: string): string {
  return `<tr><td style="padding:6px 0;color:#667085;font-size:14px;width:42%;vertical-align:top">${escapeHtml(label)}</td><td style="padding:6px 0;color:#101828;font-size:14px;font-weight:600">${escapeHtml(value)}</td></tr>`;
}

function layout(args: {
  preheader: string;
  heading: string;
  intro: string;
  rows: string;
  extra?: string;
  businessName: string;
}): string {
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="x-apple-disable-message-reformatting"><title>${escapeHtml(args.heading)}</title></head>
<body style="margin:0;padding:0;background:#f2f4f7;font-family:Arial,Helvetica,sans-serif">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">${escapeHtml(args.preheader)}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f2f4f7"><tr><td align="center" style="padding:24px 12px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:600px;background:#ffffff;border-radius:12px">
<tr><td style="padding:28px 28px 8px"><h1 style="margin:0;font-size:22px;line-height:28px;color:#101828">${escapeHtml(args.heading)}</h1></td></tr>
<tr><td style="padding:8px 28px;font-size:15px;line-height:22px;color:#344054">${args.intro}</td></tr>
<tr><td style="padding:8px 28px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="border-top:1px solid #eaecf0;border-bottom:1px solid #eaecf0">${args.rows}</table></td></tr>
${args.extra ? `<tr><td style="padding:8px 28px;font-size:14px;line-height:21px;color:#344054">${args.extra}</td></tr>` : ""}
<tr><td style="padding:16px 28px 28px;font-size:14px;color:#344054">Thank you,<br><strong>${escapeHtml(args.businessName)}</strong></td></tr>
</table></td></tr></table></body></html>`;
}

export function renderWelcomeEmail(input: WelcomeEmailInput): RenderedEmail {
  const subject = headerSafe(`Welcome to ${input.propertyName}!`);
  const moveOut = input.expectedMoveOutDate?.trim() || null;
  const lines = [
    `Dear ${input.tenantName},`,
    "",
    `Welcome to ${input.propertyName}!`,
    "We are happy to have you as our resident.",
    "",
    "Your accommodation details:",
    `Property: ${input.propertyName}`,
    `Room: ${input.roomName}`,
    `Bed: ${input.bedName}`,
    `Move-in date: ${input.moveInDate}`,
    ...(moveOut ? [`Expected move-out date: ${moveOut}`] : []),
    "",
    "Please contact the property management team if you need assistance.",
    "",
    "Thank you,",
    input.businessName,
  ];
  const html = layout({
    preheader: `Your room and bed details at ${input.propertyName}`,
    heading: `Welcome to ${input.propertyName}!`,
    intro: `Dear ${escapeHtml(input.tenantName)},<br><br>We are happy to have you as our resident. Here are your accommodation details:`,
    rows: [
      row("Property", input.propertyName),
      row("Room", input.roomName),
      row("Bed", input.bedName),
      row("Move-in date", input.moveInDate),
      ...(moveOut ? [row("Expected move-out date", moveOut)] : []),
    ].join(""),
    extra:
      "Please contact the property management team if you need assistance.",
    businessName: input.businessName,
  });
  return { subject, text: lines.join("\n"), html };
}

export function renderRentEmail(input: RentEmailInput): RenderedEmail {
  const subject = headerSafe(
    `Monthly Rent Reminder – ${input.propertyName} – ${input.invoiceNumber}`,
  );
  const link = safeHttpsUrl(input.paymentLink);
  const instructions = input.paymentInstructions?.trim() || null;
  const text = [
    `Hello ${input.tenantName},`,
    "",
    `A gentle reminder from ${input.propertyName}.`,
    "",
    `Invoice: ${input.invoiceNumber}`,
    `Rent amount: ${input.rentAmount}`,
    `Outstanding amount: ${input.outstandingAmount}`,
    `Due date: ${input.dueDate}`,
    ...(link ? ["", `Pay securely: ${link}`] : []),
    ...(instructions ? ["", "How to pay:", instructions] : []),
    "",
    "Thank you,",
    input.businessName,
  ].join("\n");

  const button = link
    ? `<p style="margin:12px 0"><a href="${escapeHtml(link)}" style="display:inline-block;background:#1d4ed8;color:#ffffff;text-decoration:none;font-weight:700;padding:12px 22px;border-radius:8px">Pay now</a></p>`
    : "";
  const how = instructions
    ? `<p style="margin:12px 0 4px;font-weight:700">How to pay</p><p style="margin:0;white-space:pre-line">${escapeHtml(instructions)}</p>`
    : "";
  const html = layout({
    preheader: `Rent for invoice ${input.invoiceNumber} is due on ${input.dueDate}`,
    heading: "Monthly rent reminder",
    intro: `Hello ${escapeHtml(input.tenantName)},<br><br>A gentle reminder from <strong>${escapeHtml(input.propertyName)}</strong>.`,
    rows: [
      row("Invoice", input.invoiceNumber),
      row("Rent amount", input.rentAmount),
      row("Outstanding amount", input.outstandingAmount),
      row("Due date", input.dueDate),
    ].join(""),
    extra: `${button}${how}` || undefined,
    businessName: input.businessName,
  });
  return { subject, text, html };
}
