import { Job } from "bullmq";
import {
  AllocationStatus,
  InvoiceStatus,
  NotificationChannel,
  NotificationStatus,
  NotificationType,
  WhatsAppTemplateStatus,
} from "../prisma/generated-prisma";
import { CommunicationsProcessor } from "./communications.processor";
import {
  WhatsAppCloudClient,
  WhatsAppCloudError,
} from "./whatsapp/whatsapp-cloud.client";
import { WHATSAPP_TEMPLATES } from "./domain/whatsapp-templates";

describe("CommunicationsProcessor WhatsApp delivery", () => {
  const createProcessor = (overrides: {
    log?: Record<string, any>;
    setting?: Record<string, any>;
    template?: Record<string, any> | null;
    cloudSettings?: Record<string, any> | null;
  } = {}) => {
    const log = {
      id: "notification-1",
      organizationId: "org-1",
      propertyId: "property-1",
      tenantId: "tenant-1",
      invoiceId: "invoice-1",
      allocationId: "allocation-1",
      channel: NotificationChannel.WHATSAPP,
      type: NotificationType.RENT_REMINDER,
      status: NotificationStatus.QUEUED,
      recipient: "9876543210",
      params: {
        tenantName: "Priya Tenant",
        propertyName: "Oak Tree Homes",
      },
      property: { name: "Oak Tree Homes" },
      tenant: {
        id: "tenant-1",
        firstName: "Priya",
        lastName: "Tenant",
        isActive: true,
        emailOptedOutAt: null,
        whatsappConsentAt: new Date("2026-01-01T00:00:00.000Z"),
        whatsappOptedOutAt: null,
        phone: "9876543210",
      },
      invoice: {
        id: "invoice-1",
        number: "INV-1",
        status: InvoiceStatus.ISSUED,
        totalPaise: 800000,
        dueAt: new Date("2026-12-20T00:00:00.000Z"),
        tenantId: "tenant-1",
        allocationId: "allocation-1",
      },
      allocation: {
        id: "allocation-1",
        status: AllocationStatus.ACTIVE,
        tenantId: "tenant-1",
        startedAt: new Date("2026-10-01T00:00:00.000Z"),
        expectedMoveOutDate: null,
        bed: { name: "B1", room: { name: "204" } },
      },
    };
    if (overrides.log) {
      const {
        tenant: tenantOverrides,
        invoice: invoiceOverrides,
        allocation: allocationOverrides,
        ...logOverrides
      } = overrides.log;
      Object.assign(log, logOverrides);
      if (tenantOverrides) Object.assign(log.tenant, tenantOverrides);
      if (invoiceOverrides) Object.assign(log.invoice, invoiceOverrides);
      if (allocationOverrides)
        Object.assign(log.allocation, allocationOverrides);
    }
    const prisma = {
      notificationLog: {
        findFirst: jest.fn().mockResolvedValue(log),
        update: jest.fn().mockResolvedValue({ attempts: 1 }),
        updateMany: jest.fn().mockResolvedValue({ count: 1 }),
      },
      whatsAppTemplate: {
        findFirst: jest.fn().mockResolvedValue(
          overrides.template === undefined
            ? {
                name: WHATSAPP_TEMPLATES.RENT_REMINDER.name,
                language: WHATSAPP_TEMPLATES.RENT_REMINDER.language,
                status: WhatsAppTemplateStatus.APPROVED,
              }
            : overrides.template,
        ),
      },
    };
    const settings = {
      resolveForNotification: jest.fn().mockResolvedValue({
        emailWelcomeEnabled: false,
        emailRentInvoiceEnabled: false,
        emailRentReminderEnabled: false,
        whatsappWelcomeEnabled: true,
        whatsappRentReminderEnabled: true,
        ...overrides.setting,
      }),
    };
    const integrations = {
      getUsableWhatsAppSettings: jest
        .fn()
        .mockResolvedValue(
          overrides.cloudSettings === undefined
            ? {
                wabaId: "waba-1",
                phoneNumberId: "phone-1",
                apiVersion: "v21.0",
                accessToken: "private-token",
              }
            : overrides.cloudSettings,
        ),
    };
    const billing = {
      getInvoiceOutstandingPaise: jest.fn().mockResolvedValue(650000),
    };
    const whatsapp = {
      sendTemplate: jest.fn().mockResolvedValue({ messageId: "wamid.1" }),
    };
    const processor = new CommunicationsProcessor(
      prisma as any,
      integrations as any,
      settings as any,
      billing as any,
      {} as any,
      undefined,
      whatsapp as unknown as WhatsAppCloudClient,
    );
    return { processor, prisma, settings, integrations, billing, whatsapp, log };
  };

  const run = (processor: CommunicationsProcessor) =>
    processor.process({
      name: "send",
      data: {
        organizationId: "org-1",
        notificationLogId: "notification-1",
      },
    } as Job);

  it.each([
    [
      "missing consent",
      { tenant: { whatsappConsentAt: null } },
      undefined,
      "whatsapp_consent_missing",
      undefined,
    ],
    [
      "opted out",
      { tenant: { whatsappOptedOutAt: new Date() } },
      undefined,
      "whatsapp_opted_out",
      undefined,
    ],
    [
      "invalid phone",
      { tenant: { phone: "not-a-phone" } },
      undefined,
      "invalid_phone",
      undefined,
    ],
    [
      "inactive tenant",
      { tenant: { isActive: false } },
      undefined,
      "Tenant is inactive or opted out",
      undefined,
    ],
    ["unapproved template", {}, null, "template_not_approved", undefined],
    [
      "disabled setting",
      {},
      undefined,
      "whatsapp_setting_disabled",
      { whatsappRentReminderEnabled: false },
    ],
    [
      "ended allocation",
      { allocation: { status: AllocationStatus.ENDED } },
      undefined,
      "Allocation is not active",
      undefined,
    ],
    [
      "paid invoice",
      { invoice: { status: InvoiceStatus.PAID } },
      undefined,
      "Invoice is not payable",
      undefined,
    ],
  ] as const)(
    "skips %s with the expected reason",
    async (_name, logOverrides, template, reason, settingOverrides) => {
      const { processor, prisma } = createProcessor({
        log: logOverrides as Record<string, any>,
        template,
        setting: settingOverrides,
      });

      await run(processor);

      expect(prisma.notificationLog.update).toHaveBeenCalledWith(
        expect.objectContaining({
          data: expect.objectContaining({
            status: NotificationStatus.SKIPPED,
            skipReason: reason,
          }),
        }),
      );
    },
  );

  it("sends an approved reminder with normalized phone and ledger balance", async () => {
    const { processor, prisma, billing, whatsapp } = createProcessor();

    await run(processor);

    expect(billing.getInvoiceOutstandingPaise).toHaveBeenCalledWith(
      "org-1",
      "invoice-1",
    );
    expect(whatsapp.sendTemplate).toHaveBeenCalledWith(
      expect.objectContaining({ phoneNumberId: "phone-1" }),
      "+919876543210",
      WHATSAPP_TEMPLATES.RENT_REMINDER,
      ["Priya Tenant", "Oak Tree Homes", "₹6,500", "INV-1", "20 Dec 2026"],
    );
    expect(prisma.notificationLog.updateMany).toHaveBeenLastCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          status: NotificationStatus.SENT,
          providerMessageId: "wamid.1",
        }),
      }),
    );
  });

  it("does not regress a delivery status if a webhook advances it before send completes", async () => {
    const { processor, prisma } = createProcessor();
    prisma.notificationLog.updateMany
      .mockResolvedValueOnce({ count: 0 })
      .mockResolvedValueOnce({ count: 1 });

    await run(processor);

    expect(prisma.notificationLog.updateMany).toHaveBeenNthCalledWith(
      1,
      expect.objectContaining({
        where: { id: "notification-1", status: NotificationStatus.SENDING },
        data: expect.objectContaining({ status: NotificationStatus.SENT }),
      }),
    );
    expect(prisma.notificationLog.updateMany).toHaveBeenNthCalledWith(
      2,
      expect.objectContaining({
        where: {
          id: "notification-1",
          status: {
            in: [
              NotificationStatus.SENT,
              NotificationStatus.DELIVERED,
              NotificationStatus.READ,
            ],
          },
        },
        data: expect.not.objectContaining({ status: expect.anything() }),
      }),
    );
  });

  it("marks permanent provider errors failed without retrying", async () => {
    const { processor, prisma, whatsapp } = createProcessor();
    whatsapp.sendTemplate.mockRejectedValue(
      new WhatsAppCloudError("The WhatsApp template is missing.", "132001", false, 400),
    );

    await expect(run(processor)).resolves.toBeUndefined();
    expect(prisma.notificationLog.updateMany).toHaveBeenLastCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          status: NotificationStatus.FAILED,
          failureCode: "132001",
        }),
      }),
    );
  });

  it("requeues temporary provider errors for BullMQ retry", async () => {
    const { processor, prisma, whatsapp } = createProcessor();
    const failure = new WhatsAppCloudError(
      "WhatsApp is rate-limited.",
      "80007",
      true,
      429,
    );
    whatsapp.sendTemplate.mockRejectedValue(failure);

    await expect(run(processor)).rejects.toBe(failure);
    expect(prisma.notificationLog.updateMany).toHaveBeenLastCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          status: NotificationStatus.QUEUED,
          failureCode: null,
          failureReason: null,
        }),
      }),
    );
  });
});
