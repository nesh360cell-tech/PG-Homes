import { createHmac } from "node:crypto";
import {
  NotificationChannel,
  NotificationStatus,
} from "../../prisma/generated-prisma";
import { WhatsAppWebhookController } from "./whatsapp-webhook.controller";
import { WhatsAppWebhookService } from "./whatsapp-webhook.service";

describe("WhatsAppWebhookService", () => {
  const previousAppSecret = process.env.WHATSAPP_APP_SECRET;
  const previousVerifyToken = process.env.WHATSAPP_WEBHOOK_VERIFY_TOKEN;
  let prisma: any;
  let queue: any;
  let service: WhatsAppWebhookService;

  beforeEach(() => {
    prisma = {
      organizationIntegration: { findMany: jest.fn() },
      notificationLog: {
        findFirst: jest.fn(),
        updateMany: jest.fn(),
      },
      tenant: { findMany: jest.fn() },
      $transaction: jest.fn(),
    };
    queue = { add: jest.fn() };
    service = new WhatsAppWebhookService(prisma, queue);
  });

  afterEach(() => {
    if (previousAppSecret === undefined) delete process.env.WHATSAPP_APP_SECRET;
    else process.env.WHATSAPP_APP_SECRET = previousAppSecret;
    if (previousVerifyToken === undefined)
      delete process.env.WHATSAPP_WEBHOOK_VERIFY_TOKEN;
    else process.env.WHATSAPP_WEBHOOK_VERIFY_TOKEN = previousVerifyToken;
  });

  it("verifies the Meta GET handshake only for the configured subscribe token", () => {
    process.env.WHATSAPP_WEBHOOK_VERIFY_TOKEN = "private-verify-token";

    expect(service.verifyHandshake("subscribe", "private-verify-token")).toBe(
      true,
    );
    expect(service.verifyHandshake("subscribe", "incorrect")).toBe(false);
    expect(service.verifyHandshake("unsubscribe", "private-verify-token")).toBe(
      false,
    );
    expect(service.verifyHandshake("subscribe", undefined)).toBe(false);
  });

  it("validates valid, missing, tampered, and malformed signatures", () => {
    process.env.WHATSAPP_APP_SECRET = "private-app-secret";
    const body = Buffer.from('{"entry":[]}');
    const signature = `sha256=${createHmac("sha256", process.env.WHATSAPP_APP_SECRET)
      .update(body)
      .digest("hex")}`;
    const tamperedBody = Buffer.from('{"entry":[{}]}');

    expect(service.verifySignature(body, signature)).toBe(true);
    expect(service.verifySignature(body, undefined)).toBe(false);
    expect(service.verifySignature(tamperedBody, signature)).toBe(false);
    expect(service.verifySignature(body, "sha256=invalid")).toBe(false);
  });

  it("echoes the verification challenge and quickly acknowledges a valid webhook", async () => {
    const webhook = {
      verifyHandshake: jest.fn().mockReturnValue(true),
      verifySignature: jest.fn().mockReturnValue(true),
      enqueueVerifiedPayload: jest.fn().mockResolvedValue(undefined),
    };
    const controller = new WhatsAppWebhookController(
      webhook as unknown as WhatsAppWebhookService,
    );
    const response = {
      status: jest.fn().mockReturnThis(),
      type: jest.fn().mockReturnThis(),
      send: jest.fn().mockReturnThis(),
      json: jest.fn().mockReturnThis(),
    };

    controller.verify(
      {
        "hub.mode": "subscribe",
        "hub.verify_token": "verify-token",
        "hub.challenge": "challenge-value",
      },
      response as any,
    );
    expect(response.send).toHaveBeenCalledWith("challenge-value");

    const body = Buffer.from('{"entry":[]}');
    await controller.receive(
      {
        rawBody: body,
        headers: { "x-hub-signature-256": "sha256=signature" },
      } as any,
      response as any,
    );
    expect(webhook.enqueueVerifiedPayload).toHaveBeenCalledWith({
      entry: [],
    });
    expect(response.json).toHaveBeenCalledWith({ received: true });
  });

  it("only advances provider statuses and ignores duplicate or stale events", async () => {
    let rowStatus = NotificationStatus.SENT;
    prisma.organizationIntegration.findMany.mockResolvedValue([
      {
        organizationId: "org-1",
        config: { phoneNumberId: "phone-1", wabaId: "waba-1" },
      },
    ]);
    prisma.notificationLog.findFirst.mockImplementation(async () => ({
      id: "notification-1",
      status: rowStatus,
    }));
    prisma.notificationLog.updateMany.mockImplementation(
      async ({ where, data }: any) => {
        if (where.status.in.includes(rowStatus)) {
          rowStatus = data.status;
          return { count: 1 };
        }
        return { count: 0 };
      },
    );

    const event = (status: string) => ({
      entry: [
        {
          id: "waba-1",
          changes: [
            {
              value: {
                metadata: { phone_number_id: "phone-1" },
                statuses: [
                  {
                    id: "wamid.1",
                    status,
                    timestamp: "1797278400",
                  },
                ],
              },
            },
          ],
        },
      ],
    });

    await service.processPayload(event("read"));
    expect(rowStatus).toBe(NotificationStatus.READ);
    await service.processPayload(event("delivered"));
    await service.processPayload(event("sent"));
    expect(rowStatus).toBe(NotificationStatus.READ);
    expect(prisma.notificationLog.updateMany).toHaveBeenCalledTimes(1);
    expect(prisma.notificationLog.findFirst).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          organizationId: "org-1",
          channel: NotificationChannel.WHATSAPP,
          providerMessageId: "wamid.1",
        }),
      }),
    );
  });

  it("audits STOP only once and scopes the phone match to its organization", async () => {
    let optedOutAt: Date | null = null;
    const transaction = {
      tenant: {
        updateMany: jest.fn(async ({ where, data }: any) => {
          if (where.whatsappOptedOutAt === null && optedOutAt === null) {
            optedOutAt = data.whatsappOptedOutAt;
            return { count: 1 };
          }
          return { count: 0 };
        }),
      },
      auditEvent: { create: jest.fn() },
    };
    prisma.organizationIntegration.findMany.mockResolvedValue([
      {
        organizationId: "org-1",
        config: { phoneNumberId: "phone-1", wabaId: "waba-1" },
      },
    ]);
    prisma.tenant.findMany.mockResolvedValue([
      {
        id: "tenant-1",
        propertyId: "property-1",
        phone: "9876543210",
        whatsappOptedOutAt: null,
      },
    ]);
    prisma.$transaction.mockImplementation(async (callback: any) =>
      callback(transaction),
    );
    const event = {
      entry: [
        {
          id: "waba-1",
          changes: [
            {
              value: {
                metadata: { phone_number_id: "phone-1" },
                messages: [
                  {
                    from: "919876543210",
                    type: "text",
                    text: { body: " stop " },
                    timestamp: "1797278400",
                  },
                ],
              },
            },
          ],
        },
      ],
    };

    await service.processPayload(event);
    await service.processPayload(event);

    expect(optedOutAt).toBeInstanceOf(Date);
    expect(prisma.tenant.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          organizationId: "org-1",
        }),
      }),
    );
    expect(transaction.auditEvent.create).toHaveBeenCalledTimes(1);
    expect(transaction.auditEvent.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          organizationId: "org-1",
          entityId: "tenant-1",
          action: "tenant.whatsapp.opted_out",
        }),
      }),
    );
  });
});
