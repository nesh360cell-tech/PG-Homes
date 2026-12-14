import { normalizeToE164, toWhatsAppRecipient } from "./phone";
import { formatIstDate, formatRupees, formatUtcDay } from "./format";
import {
  daysUntilDue,
  reminderOffsetsDue,
  sanitizeOffsets,
} from "./reminder-schedule";
import { notificationKey } from "./idempotency";
import { renderRentEmail, renderWelcomeEmail } from "./email-templates";
import {
  WHATSAPP_TEMPLATES,
  bodyVariableCount,
  buildTemplatePayload,
  sanitizeParam,
} from "./whatsapp-templates";

describe("phone", () => {
  it("normalises common Indian formats", () => {
    expect(normalizeToE164("98765 43210")).toBe("+919876543210");
    expect(normalizeToE164("09876543210")).toBe("+919876543210");
    expect(normalizeToE164("919876543210")).toBe("+919876543210");
    expect(normalizeToE164("+91 98765-43210")).toBe("+919876543210");
    expect(normalizeToE164("0091 9876543210")).toBe("+919876543210");
  });
  it("accepts other international numbers with +", () => {
    expect(normalizeToE164("+1 (415) 555-2671")).toBe("+14155552671");
  });
  it("rejects untrustworthy input", () => {
    expect(normalizeToE164("12345")).toBe(null);
    expect(normalizeToE164("5876543210")).toBe(null);
    expect(normalizeToE164("abc")).toBe(null);
    expect(normalizeToE164("")).toBe(null);
    expect(normalizeToE164(null)).toBe(null);
    expect(normalizeToE164("+0123456789")).toBe(null);
  });
  it("strips + for the Cloud API", () => {
    expect(toWhatsAppRecipient("+919876543210")).toBe("919876543210");
  });
});

describe("format", () => {
  it("formats rupees with Indian grouping", () => {
    expect(formatRupees(800000n)).toBe("₹8,000");
    expect(formatRupees(0n)).toBe("₹0");
    expect(formatRupees(9900n)).toBe("₹99");
    expect(formatRupees(12500050n)).toBe("₹1,25,000.50");
    expect(formatRupees(10000000n)).toBe("₹1,00,000");
    expect(formatRupees(123456789n)).toBe("₹12,34,567.89");
    expect(formatRupees(-50000n)).toBe("-₹500");
    expect(formatRupees(250505)).toBe("₹2,505.05");
  });
  it("formats dates", () => {
    expect(formatUtcDay(new Date("2027-01-05T00:00:00Z"))).toBe("5 Jan 2027");
    expect(formatIstDate(new Date("2026-12-31T20:00:00Z"))).toBe("1 Jan 2027");
  });
});

describe("reminder schedule (India time)", () => {
  const due = new Date("2027-01-10T00:00:00Z");
  it("counts days using the India calendar date", () => {
    // 2027-01-06 20:00 UTC is already 7 Jan 01:30 IST
    expect(daysUntilDue(due, new Date("2027-01-06T20:00:00Z"))).toBe(3);
    expect(daysUntilDue(due, new Date("2027-01-06T10:00:00Z"))).toBe(4);
    expect(daysUntilDue(due, new Date("2027-01-10T05:00:00Z"))).toBe(0);
    expect(daysUntilDue(due, new Date("2027-01-12T05:00:00Z"))).toBe(-2);
  });
  it("waits for the send hour in IST", () => {
    // 04:00 UTC = 09:30 IST, before 10:00
    expect(
      reminderOffsetsDue(due, [3], new Date("2027-01-07T04:00:00Z"), 10),
    ).toEqual([]);
    // 05:00 UTC = 10:30 IST
    expect(
      reminderOffsetsDue(due, [3], new Date("2027-01-07T05:00:00Z"), 10),
    ).toEqual([3]);
    // still due later that day, so an hourly job cannot miss it
    expect(
      reminderOffsetsDue(due, [3], new Date("2027-01-07T15:00:00Z"), 10),
    ).toEqual([3]);
  });
  it("does not fire for offsets that are not today", () => {
    expect(
      reminderOffsetsDue(due, [3, 0], new Date("2027-01-08T05:00:00Z"), 10),
    ).toEqual([]);
    expect(
      reminderOffsetsDue(due, [3, 0], new Date("2027-01-10T05:00:00Z"), 10),
    ).toEqual([0]);
  });
  it("sanitises owner offsets", () => {
    expect(
      sanitizeOffsets([3, 3, 0, -2, 99, 1.5, "2", -31, 7, 5, 4, 2]),
    ).toEqual([7, 5, 4, 3, 2]);
    expect(sanitizeOffsets([])).toEqual([]);
  });
});

describe("idempotency keys", () => {
  it("are stable and distinct per intent", () => {
    expect(notificationKey.tenantWelcome("EMAIL", "t1")).toBe(
      "TENANT_WELCOME:EMAIL:t1",
    );
    expect(notificationKey.rentReminder("WHATSAPP", "inv1", 3)).toBe(
      "RENT_REMINDER:WHATSAPP:inv1:3",
    );
    expect(notificationKey.rentReminder("EMAIL", "inv1", 3)).not.toBe(
      notificationKey.rentReminder("WHATSAPP", "inv1", 3),
    );
    expect(notificationKey.manualReminder("EMAIL", "inv1", "r1")).not.toBe(
      notificationKey.manualReminder("EMAIL", "inv1", "r2"),
    );
  });
});

describe("email templates", () => {
  const rent = {
    tenantName: "Priya <script>",
    propertyName: "Oak Tree PG",
    invoiceNumber: "INV-2027-AB12",
    rentAmount: "₹8,000",
    outstandingAmount: "₹8,000",
    dueDate: "5 Jan 2027",
    businessName: "Oak Tree Homes",
  };
  it("renders the rent email with the required subject and escapes HTML", () => {
    const mail = renderRentEmail(rent);
    expect(mail.subject).toBe(
      "Monthly Rent Reminder – Oak Tree PG – INV-2027-AB12",
    );
    expect(mail.html.includes("<script>")).toBe(false);
    expect(mail.html.includes("Priya &lt;script&gt;")).toBe(true);
    expect(mail.html.includes("viewport")).toBe(true);
    expect(mail.text.includes("Outstanding amount: ₹8,000")).toBe(true);
  });
  it("only renders https payment links", () => {
    expect(
      renderRentEmail({
        ...rent,
        paymentLink: "https://rzp.io/x",
      }).html.includes('href="https://rzp.io/x"'),
    ).toBe(true);
    expect(
      renderRentEmail({
        ...rent,
        paymentLink: "javascript:alert(1)",
      }).html.includes("javascript:"),
    ).toBe(false);
    expect(
      renderRentEmail({
        ...rent,
        paymentLink: "http://insecure.example",
      }).html.includes("href="),
    ).toBe(false);
  });
  it("shows payment instructions when there is no link", () => {
    const mail = renderRentEmail({
      ...rent,
      paymentInstructions: "UPI: oaktree@bank",
    });
    expect(mail.text.includes("UPI: oaktree@bank")).toBe(true);
    expect(mail.html.includes("How to pay")).toBe(true);
  });
  it("keeps header injection out of subjects", () => {
    const mail = renderRentEmail({
      ...rent,
      propertyName: "A\r\nBcc: evil@x.com",
    });
    expect(/[\r\n]/.test(mail.subject)).toBe(false);
  });
  it("renders the welcome email and omits move-out when absent", () => {
    const base = {
      tenantName: "Priya",
      propertyName: "Oak Tree PG",
      roomName: "204",
      bedName: "B2",
      moveInDate: "1 Jan 2027",
      businessName: "Oak Tree Homes",
    };
    const withOut = renderWelcomeEmail({
      ...base,
      expectedMoveOutDate: "1 Jan 2028",
    });
    expect(withOut.subject).toBe("Welcome to Oak Tree PG!");
    expect(withOut.text.includes("Expected move-out date: 1 Jan 2028")).toBe(
      true,
    );
    const without = renderWelcomeEmail(base);
    expect(without.text.includes("Expected move-out")).toBe(false);
    expect(without.html.includes("Expected move-out")).toBe(false);
  });
});

describe("whatsapp templates", () => {
  it("declare as many variables as parameters, none at the edges", () => {
    for (const spec of Object.values(WHATSAPP_TEMPLATES)) {
      expect(bodyVariableCount(spec.body)).toBe(spec.paramKeys.length);
      expect(spec.examples.length).toBe(spec.paramKeys.length);
      expect(/^\{\{/.test(spec.body)).toBe(false);
      expect(/\}\}\.?$/.test(spec.body)).toBe(false);
      expect(/\}\}\s*\{\{/.test(spec.body)).toBe(false);
    }
  });
  it("builds a Cloud API template payload", () => {
    const p = buildTemplatePayload(
      "+919876543210",
      WHATSAPP_TEMPLATES.RENT_REMINDER,
      ["Priya", "Oak Tree PG", "₹8,000", "INV-1", "5 Jan 2027"],
    );
    expect(p.to).toBe("919876543210");
    expect(p.type).toBe("template");
    expect(p.template.name).toBe("oaktree_rent_reminder");
    expect(p.template.components[0].parameters.length).toBe(5);
    expect(p.template.components[0].parameters[2].text).toBe("₹8,000");
  });
  it("cleans parameters Meta would reject", () => {
    expect(sanitizeParam("a\nb\tc   d")).toBe("a b c d");
    expect(sanitizeParam("   ")).toBe("-");
  });
});
