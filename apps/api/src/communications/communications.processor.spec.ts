import {
  AllocationStatus,
  InvoiceStatus,
  NotificationChannel,
  NotificationStatus,
  NotificationType,
} from "../prisma/generated-prisma";
import { CommunicationsProcessor } from "./communications.processor";
import { OrgMailDeliveryError } from "./email/org-mailer.service";

describe("CommunicationsProcessor", () => {
  const smtp = {
    host: "smtp.example.test",
    port: 587,
    secure: false,
    username: "smtp-user",
    password: "smtp-password",
    fromEmail: "owner@example.test",
    senderName: "Oak Tree Homes",
  };
  const setting = {
    emailWelcomeEnabled: true,
    emailRentInvoiceEnabled: true,
    emailRentReminderEnabled: true,
    whatsappWelcomeEnabled: false,
    whatsappRentReminderEnabled: false,
    reminderOffsetsDays: [3],
    sendHour: 10,
    timezone: "Asia/Kolkata",
    paymentInstructions: null,
  };

  function createProcessor(logOverrides: Record<string, unknown> = {}) {
    const log = {
      id: "notification-a",
      organizationId: "org-a",
      propertyId: "property-a",
      tenantId: "tenant-a",
      invoiceId: "invoice-a",
      allocationId: "allocation-a",
      channel: NotificationChannel.EMAIL,
      type: NotificationType.RENT_REMINDER,
      status: NotificationStatus.QUEUED,
      recipient: "tenant@example.test",
      params: null,
      property: { id: "property-a", name: "Oak House" },
      tenant: {
        id: "tenant-a",
        firstName: "Tenant",
        lastName: "One",
        isActive: true,
        emailOptedOutAt: null,
        property: { name: "Oak House" },
      },
      invoice: {
        id: "invoice-a",
        number: "INV-001",
        status: InvoiceStatus.ISSUED,
        totalPaise: 800000n,
        dueAt: new Date("2027-01-10T00:00:00.000Z"),
        tenantId: "tenant-a",
        allocationId: "allocation-a",
      },
      allocation: {
        id: "allocation-a",
        status: AllocationStatus.ACTIVE,
        tenantId: "tenant-a",
        startedAt: new Date("2027-01-01T00:00:00.000Z"),
        expectedMoveOutDate: null,
        bed: { name: "Bed 1", room: { name: "Room 1" } },
      },
      ...logOverrides,
    };
    const prisma = {
      notificationLog: {
        findFirst: jest.fn().mockResolvedValue(log),
        update: jest.fn().mockResolvedValue({ attempts: 1 }),
      },
    };
    const integrations = {
      getUsableEmailSettings: jest.fn().mockResolvedValue(smtp),
    };
    const settings = {
      resolveForNotification: jest.fn().mockResolvedValue(setting),
    };
    const billing = {
      getInvoiceOutstandingPaise: jest.fn().mockResolvedValue(800000n),
    };
    const mailer = {
      send: jest.fn().mockResolvedValue({ messageId: "provider-a" }),
    };
    const processor = new CommunicationsProcessor(
      prisma as never,
      integrations as never,
      settings as never,
      billing as never,
      mailer as never,
    );
    return { processor, prisma, integrations, settings, billing, mailer, log };
  }

  function job() {
    return {
      data: {
        organizationId: "org-a",
        notificationLogId: "notification-a",
      },
      name: "send",
    } as never;
  }

  it.each([
    ["integration disabled", { integration: null }],
    [
      "setting disabled",
      { setting: { ...setting, emailRentReminderEnabled: false } },
    ],
    [
      "tenant opted out",
      {
        log: {
          tenant: {
            id: "tenant-a",
            firstName: "Tenant",
            lastName: "One",
            isActive: true,
            emailOptedOutAt: new Date(),
            property: { name: "Oak House" },
          },
        },
      },
    ],
    [
      "invoice paid",
      {
        log: {
          invoice: {
            id: "invoice-a",
            number: "INV-001",
            status: InvoiceStatus.PAID,
            totalPaise: 800000n,
            dueAt: new Date("2027-01-10T00:00:00.000Z"),
            tenantId: "tenant-a",
            allocationId: "allocation-a",
          },
        },
      },
    ],
    [
      "allocation ended",
      {
        log: {
          allocation: {
            id: "allocation-a",
            status: AllocationStatus.ENDED,
            tenantId: "tenant-a",
            startedAt: new Date("2027-01-01T00:00:00.000Z"),
            expectedMoveOutDate: null,
            bed: { name: "Bed 1", room: { name: "Room 1" } },
          },
        },
      },
    ],
  ])("marks %s as SKIPPED", async (_name, scenario) => {
    const scenarioRecord = scenario as Record<string, unknown>;
    const target = createProcessor(
      scenarioRecord.log as Record<string, unknown> | undefined,
    );
    if ("integration" in scenario) {
      target.integrations.getUsableEmailSettings.mockResolvedValue(null);
    }
    if ("setting" in scenario) {
      target.settings.resolveForNotification.mockResolvedValue(
        scenario.setting,
      );
    }

    await target.processor.process(job());

    expect(target.prisma.notificationLog.update).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          status: NotificationStatus.SKIPPED,
        }),
      }),
    );
  });

  it("marks permanent SMTP failures FAILED without throwing", async () => {
    const target = createProcessor();
    target.mailer.send.mockRejectedValue(
      new OrgMailDeliveryError(
        "The SMTP server rejected the username or password.",
        "SMTP_AUTH_REJECTED",
        false,
      ),
    );

    await expect(target.processor.process(job())).resolves.toBeUndefined();
    expect(target.prisma.notificationLog.update).toHaveBeenLastCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          status: NotificationStatus.FAILED,
          failureCode: "SMTP_AUTH_REJECTED",
        }),
      }),
    );
  });

  it("throws temporary SMTP failures so BullMQ retries", async () => {
    const target = createProcessor();
    target.mailer.send.mockRejectedValue(
      new OrgMailDeliveryError(
        "Could not connect to the SMTP server.",
        "SMTP_TEMPORARY",
        true,
      ),
    );

    await expect(target.processor.process(job())).rejects.toBeInstanceOf(
      OrgMailDeliveryError,
    );
    expect(target.prisma.notificationLog.update).toHaveBeenLastCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          status: NotificationStatus.QUEUED,
        }),
      }),
    );
  });

  it("scans hourly reminders once per invoice and offset across repeated runs", async () => {
    const keys = new Set<string>();
    const notifications = {
      enqueue: jest
        .fn()
        .mockImplementation(async (input: { idempotencyKey: string }) => {
          keys.add(input.idempotencyKey);
        }),
    };
    const prisma = {
      organization: {
        findMany: jest
          .fn()
          .mockResolvedValue([{ id: "org-a", name: "Oak Tree Homes" }]),
      },
      property: {
        findMany: jest
          .fn()
          .mockResolvedValueOnce([{ id: "property-a", name: "Oak House" }])
          .mockResolvedValueOnce([])
          .mockResolvedValueOnce([{ id: "property-a", name: "Oak House" }])
          .mockResolvedValueOnce([]),
      },
      invoice: {
        findMany: jest
          .fn()
          .mockResolvedValueOnce([
            {
              id: "invoice-a",
              dueAt: new Date("2027-01-10T00:00:00.000Z"),
              tenantId: "tenant-a",
              allocationId: "allocation-a",
              tenant: {
                email: "tenant@example.test",
                firstName: "Tenant",
                lastName: "One",
              },
            },
          ])
          .mockResolvedValueOnce([])
          .mockResolvedValueOnce([
            {
              id: "invoice-a",
              dueAt: new Date("2027-01-10T00:00:00.000Z"),
              tenantId: "tenant-a",
              allocationId: "allocation-a",
              tenant: {
                email: "tenant@example.test",
                firstName: "Tenant",
                lastName: "One",
              },
            },
          ])
          .mockResolvedValueOnce([]),
      },
    };
    const processor = new CommunicationsProcessor(
      prisma as never,
      { getUsableEmailSettings: jest.fn() } as never,
      {
        resolveForNotification: jest.fn().mockResolvedValue({
          ...setting,
          reminderOffsetsDays: [3],
          sendHour: 10,
        }),
      } as never,
      { getInvoiceOutstandingPaise: jest.fn() } as never,
      { send: jest.fn() } as never,
      notifications as never,
    );

    const now = new Date("2027-01-07T05:00:00.000Z");
    await processor.scanRentReminders(now);
    await processor.scanRentReminders(now);

    expect(keys).toEqual(new Set(["RENT_REMINDER:EMAIL:invoice-a:3"]));
  });

  it("does not scan reminders before sendHour in India time", async () => {
    const notifications = { enqueue: jest.fn() };
    const prisma = {
      organization: {
        findMany: jest
          .fn()
          .mockResolvedValue([{ id: "org-a", name: "Oak Tree Homes" }]),
      },
      property: {
        findMany: jest
          .fn()
          .mockResolvedValueOnce([{ id: "property-a", name: "Oak House" }])
          .mockResolvedValueOnce([]),
      },
      invoice: {
        findMany: jest
          .fn()
          .mockResolvedValueOnce([
            {
              id: "invoice-a",
              dueAt: new Date("2027-01-10T00:00:00.000Z"),
              tenantId: "tenant-a",
              allocationId: "allocation-a",
              tenant: {
                email: "tenant@example.test",
                firstName: "Tenant",
                lastName: "One",
              },
            },
          ])
          .mockResolvedValueOnce([]),
      },
    };
    const processor = new CommunicationsProcessor(
      prisma as never,
      { getUsableEmailSettings: jest.fn() } as never,
      {
        resolveForNotification: jest.fn().mockResolvedValue({
          ...setting,
          reminderOffsetsDays: [3],
          sendHour: 10,
        }),
      } as never,
      { getInvoiceOutstandingPaise: jest.fn() } as never,
      { send: jest.fn() } as never,
      notifications as never,
    );

    await processor.scanRentReminders(new Date("2027-01-07T04:00:00.000Z"));
    expect(notifications.enqueue).not.toHaveBeenCalled();
  });
});
