import { Logger } from "@nestjs/common";
import {
  IntegrationStatus,
  NotificationChannel,
  WhatsAppTemplateType,
} from "../../prisma/generated-prisma";
import { IntegrationsService } from "./integrations.service";

describe("IntegrationsService WhatsApp credentials", () => {
  const token = "never-return-this-meta-token";
  const context = {
    organizationId: "org-1",
    userId: "user-1",
    membershipId: "membership-1",
    roleId: "role-1",
    roleKey: "owner_admin",
    propertyIds: [],
  };
  let prisma: any;
  let secrets: any;
  let whatsapp: any;
  let service: IntegrationsService;
  let errorLog: jest.SpyInstance;

  beforeEach(() => {
    errorLog = jest
      .spyOn(Logger.prototype, "error")
      .mockImplementation(() => undefined);
    prisma = {
      organizationIntegration: {
        findMany: jest.fn().mockResolvedValue([]),
        findUnique: jest.fn().mockResolvedValue(null),
        upsert: jest.fn(),
        update: jest.fn(),
      },
      whatsAppTemplate: { findMany: jest.fn().mockResolvedValue([]) },
      auditEvent: { create: jest.fn() },
    };
    secrets = {
      isConfigured: jest.fn().mockReturnValue(true),
      keyVersion: 1,
      encrypt: jest.fn().mockReturnValue("encrypted-secret"),
      decrypt: jest.fn().mockReturnValue(JSON.stringify({ accessToken: token })),
    };
    whatsapp = {
      getPhoneNumber: jest.fn(),
    };
    service = new IntegrationsService(
      prisma,
      { current: () => context } as any,
      secrets,
      {} as any,
      whatsapp,
    );
  });

  afterEach(() => {
    jest.restoreAllMocks();
  });

  it("stores the token encrypted and returns only a safe connection view", async () => {
    prisma.organizationIntegration.upsert.mockImplementation(
      async ({ create }: any) => ({
        id: "integration-1",
        ...create,
        status: IntegrationStatus.PENDING_VERIFICATION,
        displayName: null,
        fromAddress: null,
        lastVerifiedAt: null,
        lastTestAt: null,
        lastError: null,
        updatedAt: new Date("2026-12-14T00:00:00.000Z"),
      }),
    );

    const result = await service.saveWhatsApp(
      {
        wabaId: "waba-1",
        phoneNumberId: "phone-1",
        accessToken: token,
        apiVersion: "v21.0",
      },
      "user-1",
    );

    expect(secrets.encrypt).toHaveBeenCalledWith(
      JSON.stringify({ accessToken: token }),
      expect.any(String),
    );
    expect(result).toMatchObject({
      channel: NotificationChannel.WHATSAPP,
      status: IntegrationStatus.PENDING_VERIFICATION,
      hasAccessToken: true,
    });
    expect(JSON.stringify(result)).not.toContain(token);
    const auditData = prisma.auditEvent.create.mock.calls[0][0].data;
    expect(JSON.stringify(auditData)).not.toContain(token);
    expect(JSON.stringify(auditData)).not.toContain("encrypted-secret");
    expect(JSON.stringify(errorLog.mock.calls)).not.toContain(token);
  });

  it("returns organization-scoped WhatsApp template approval status", async () => {
    prisma.whatsAppTemplate.findMany.mockResolvedValue([
      {
        type: WhatsAppTemplateType.TENANT_WELCOME,
        name: "oaktree_tenant_welcome",
        status: "APPROVED",
        rejectionReason: null,
        lastSyncedAt: new Date("2026-12-14T00:00:00.000Z"),
      },
    ]);

    const result = await service.getStatus();

    expect(prisma.whatsAppTemplate.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: { organizationId: "org-1" },
      }),
    );
    expect(result.whatsapp.templates).toMatchObject([
      { type: "TENANT_WELCOME", status: "APPROVED" },
    ]);
  });

  it("verifies credentials without sending a message or returning the token", async () => {
    const row = {
      id: "integration-1",
      organizationId: "org-1",
      channel: NotificationChannel.WHATSAPP,
      status: IntegrationStatus.PENDING_VERIFICATION,
      config: {
        wabaId: "waba-1",
        phoneNumberId: "phone-1",
        apiVersion: "v21.0",
      },
      secretsEncrypted: "encrypted-secret",
      secretsKeyVersion: 1,
      displayName: null,
      fromAddress: null,
      lastVerifiedAt: null,
      lastTestAt: null,
      lastError: null,
      updatedAt: new Date("2026-12-14T00:00:00.000Z"),
    };
    prisma.organizationIntegration.findUnique.mockResolvedValue(row);
    prisma.organizationIntegration.update.mockImplementation(
      async ({ data }: any) => ({ ...row, ...data }),
    );
    whatsapp.getPhoneNumber.mockResolvedValue({
      display_phone_number: "+1 555 0100",
      verified_name: "Oak Tree Homes",
    });

    const result = await service.testWhatsApp("user-1");

    expect(whatsapp.getPhoneNumber).toHaveBeenCalledWith(
      expect.objectContaining({ accessToken: token }),
    );
    expect(result).toMatchObject({
      ok: true,
      message: expect.stringContaining("No message was sent"),
      integration: {
        status: IntegrationStatus.CONNECTED,
        displayName: "Oak Tree Homes",
        fromAddress: "+1 555 0100",
        hasAccessToken: true,
      },
    });
    expect(JSON.stringify(result)).not.toContain(token);
    expect(whatsapp.getPhoneNumber).toHaveBeenCalledTimes(1);
    expect(prisma.auditEvent.create).toHaveBeenCalledTimes(1);
    expect(JSON.stringify(errorLog.mock.calls)).not.toContain(token);
  });
});
