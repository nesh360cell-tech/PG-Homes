export type Channel = "EMAIL" | "WHATSAPP";

/** Unique per (organizationId, key) in NotificationLog. One message per key, ever. */
export const notificationKey = {
  /** Once per tenant, ever (not per allocation), so transfers never re-welcome. */
  tenantWelcome: (channel: Channel, tenantId: string) =>
    `TENANT_WELCOME:${channel}:${tenantId}`,
  rentInvoice: (invoiceId: string) => `RENT_INVOICE:EMAIL:${invoiceId}`,
  rentReminder: (channel: Channel, invoiceId: string, offsetDays: number) =>
    `RENT_REMINDER:${channel}:${invoiceId}:${offsetDays}`,
  /** Manual "resend" is a new intentional send, so it carries a request id. */
  manualReminder: (channel: Channel, invoiceId: string, requestId: string) =>
    `MANUAL_REMINDER:${channel}:${invoiceId}:${requestId}`,
};
