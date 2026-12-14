import { toWhatsAppRecipient } from "./phone";

export type WhatsAppTemplateKey = "TENANT_WELCOME" | "RENT_REMINDER";

export interface WhatsAppTemplateSpec {
  name: string;
  language: string;
  category: "UTILITY";
  /** Body as submitted to Meta; {{n}} are positional variables. */
  body: string;
  /** What each {{n}} carries, in order. */
  paramKeys: readonly string[];
  /** Sample values Meta requires at submission time. */
  examples: readonly string[];
}

// Meta rules honoured here: body neither starts nor ends with a variable,
// no consecutive variables, UTILITY category (no promotional wording).
export const WHATSAPP_TEMPLATES: Record<
  WhatsAppTemplateKey,
  WhatsAppTemplateSpec
> = {
  TENANT_WELCOME: {
    name: "oaktree_tenant_welcome",
    language: "en",
    category: "UTILITY",
    body: "Hello {{1}}, welcome to {{2}}! Your room is {{3}}, bed {{4}}, and your move-in date is {{5}}. Please contact the property team if you need any help. Thank you.",
    paramKeys: [
      "tenantName",
      "propertyName",
      "roomName",
      "bedName",
      "moveInDate",
    ],
    examples: ["Priya", "Oak Tree PG", "204", "B2", "1 Jan 2027"],
  },
  RENT_REMINDER: {
    name: "oaktree_rent_reminder",
    language: "en",
    category: "UTILITY",
    body: "Hello {{1}}, a gentle reminder from {{2}}. Your rent of {{3}} for invoice {{4}} is due on {{5}}. Please complete the payment as instructed by the property team. Thank you.",
    paramKeys: [
      "tenantName",
      "propertyName",
      "outstandingAmount",
      "invoiceNumber",
      "dueDate",
    ],
    examples: [
      "Priya",
      "Oak Tree PG",
      "₹8,000",
      "INV-2027-AB12CD34EF",
      "5 Jan 2027",
    ],
  },
};

/** Template parameters may not contain newlines/tabs or long space runs. */
export function sanitizeParam(value: string): string {
  const cleaned = value
    .replace(/[\r\n\t]+/g, " ")
    .replace(/ {2,}/g, " ")
    .trim();
  return (cleaned || "-").slice(0, 1024);
}

export function buildTemplatePayload(
  toE164: string,
  spec: Pick<WhatsAppTemplateSpec, "name" | "language">,
  params: readonly string[],
) {
  return {
    messaging_product: "whatsapp",
    recipient_type: "individual",
    to: toWhatsAppRecipient(toE164),
    type: "template",
    template: {
      name: spec.name,
      language: { code: spec.language },
      components: [
        {
          type: "body",
          parameters: params.map((p) => ({
            type: "text",
            text: sanitizeParam(p),
          })),
        },
      ],
    },
  };
}

/** Variables used in a body, e.g. [1,2,3,4,5]. Used to check specs and synced templates. */
export function bodyVariableCount(body: string): number {
  const found = new Set(
    [...body.matchAll(/\{\{(\d+)\}\}/g)].map((m) => Number(m[1])),
  );
  return found.size;
}
