import "reflect-metadata";
import { randomBytes, randomUUID } from "node:crypto";
import { ExecutionContext } from "@nestjs/common";
import { Reflector } from "@nestjs/core";
import { PermissionGuard } from "../authorization/permission.guard";
import { PolicyService } from "../authorization/policy.service";
import { PrismaService } from "../prisma/prisma.service";
import {
  TenantContextService,
  TenantContextValue,
} from "../tenant/tenant-context.service";
import { SecretBoxService } from "./crypto/secret-box.service";
import { OrgMailerService } from "./email/org-mailer.service";
import { IntegrationsController } from "./integrations/integrations.controller";
import { IntegrationsService } from "./integrations/integrations.service";
import { WhatsAppCloudClient } from "./whatsapp/whatsapp-cloud.client";
import {
  SaveEmailIntegrationDto,
  TestEmailIntegrationDto,
} from "./dto/integrations.dto";

const testDatabaseUrl = process.env.TEST_DATABASE_URL;
const describeIntegration = testDatabaseUrl ? describe : describe.skip;

describeIntegration("Communication integrations PostgreSQL integration", () => {
  let prisma: PrismaService | undefined;
  let tenantContext: TenantContextService;
  let integrations: IntegrationsService;
  let controller: IntegrationsController;
  let ownerA: TenantContextValue;
  let ownerB: TenantContextValue;
  let organizationIds: string[];
  let userIds: string[];
  let mailerSend: jest.Mock;
  const originalEncryptionKey = process.env.COMMUNICATIONS_ENCRYPTION_KEY;
  const originalAllowPrivate = process.env.COMMUNICATIONS_ALLOW_PRIVATE_SMTP;

  beforeAll(async () => {
    if (!testDatabaseUrl) {
      throw new Error(
        "TEST_DATABASE_URL is required for this integration suite",
      );
    }
    const databaseName = decodeURIComponent(
      new URL(testDatabaseUrl).pathname.replace(/^\/+/, ""),
    );
    if (!/(^|[_-])test($|[_-])/i.test(databaseName)) {
      throw new Error(
        'TEST_DATABASE_URL must point to a dedicated database with "test" in its name',
      );
    }
    process.env.DATABASE_URL = testDatabaseUrl;
    process.env.COMMUNICATIONS_ENCRYPTION_KEY = randomBytes(32).toString("hex");
    process.env.COMMUNICATIONS_ALLOW_PRIVATE_SMTP = "true";

    prisma = new PrismaService();
    await prisma.$connect();
    tenantContext = new TenantContextService();
    mailerSend = jest.fn().mockResolvedValue({ messageId: "test-message" });
    integrations = new IntegrationsService(
      prisma,
      tenantContext,
      new SecretBoxService(),
      { send: mailerSend } as unknown as OrgMailerService,
      {} as WhatsAppCloudClient,
    );
    controller = new IntegrationsController(integrations);

    const suffix = randomUUID();
    const organizations = await Promise.all(
      ["A", "B"].map((name) =>
        prisma!.organization.create({
          data: {
            name: `Integrations ${name} ${suffix}`,
            slug: `integrations-${name.toLowerCase()}-${suffix}`,
          },
          select: { id: true },
        }),
      ),
    );
    organizationIds = organizations.map(({ id }) => id);

    const users = await Promise.all(
      organizationIds.map((organizationId, index) =>
        prisma!.user.create({
          data: {
            email: `integrations-owner-${index}-${suffix}@example.test`,
            name: `Integrations Owner ${index}`,
            passwordHash: "not-used-by-this-test",
          },
          select: { id: true },
        }),
      ),
    );
    userIds = users.map(({ id }) => id);
    ownerA = {
      userId: userIds[0],
      membershipId: "integrations-owner-a-membership",
      roleId: "integrations-owner-a-role",
      organizationId: organizationIds[0],
      roleKey: "owner_admin",
      propertyIds: [],
    };
    ownerB = {
      ...ownerA,
      userId: userIds[1],
      membershipId: "integrations-owner-b-membership",
      roleId: "integrations-owner-b-role",
      organizationId: organizationIds[1],
    };
  });

  afterAll(async () => {
    if (!prisma) return;
    try {
      if (organizationIds?.length) {
        await prisma.organizationIntegration.deleteMany({
          where: { organizationId: { in: organizationIds } },
        });
        await prisma.auditEvent.deleteMany({
          where: { organizationId: { in: organizationIds } },
        });
        await prisma.organization.deleteMany({
          where: { id: { in: organizationIds } },
        });
      }
      if (userIds?.length) {
        await prisma.user.deleteMany({ where: { id: { in: userIds } } });
      }
    } finally {
      await prisma.$disconnect();
      if (originalEncryptionKey === undefined) {
        delete process.env.COMMUNICATIONS_ENCRYPTION_KEY;
      } else {
        process.env.COMMUNICATIONS_ENCRYPTION_KEY = originalEncryptionKey;
      }
      if (originalAllowPrivate === undefined) {
        delete process.env.COMMUNICATIONS_ALLOW_PRIVATE_SMTP;
      } else {
        process.env.COMMUNICATIONS_ALLOW_PRIVATE_SMTP = originalAllowPrivate;
      }
    }
  });

  it("owner can PUT and GET email settings without exposing the password or ciphertext", async () => {
    const input = Object.assign(new SaveEmailIntegrationDto(), {
      senderName: "Oak Tree Homes",
      fromEmail: "owner@example.test",
      host: "127.0.0.1",
      port: 587,
      secure: false,
      username: "smtp-user",
      password: "smtp-password-that-must-not-leak",
    });

    const saved = await tenantContext.run(ownerA, () =>
      controller.saveEmail(input, {
        authUserId: ownerA.userId,
      } as never),
    );
    expect(saved).toMatchObject({
      status: "PENDING_VERIFICATION",
      hasPassword: true,
      fromAddress: "owner@example.test",
    });

    const status = await tenantContext.run(ownerA, () => controller.status());
    const output = JSON.stringify(status);
    expect(output).not.toContain("smtp-password-that-must-not-leak");
    expect(output).not.toContain("secretsEncrypted");
    expect(output).not.toContain("ciphertext");
    expect(status.email).toMatchObject({
      config: {
        host: "127.0.0.1",
        username: "smtp-user",
      },
      hasPassword: true,
    });
  });

  it("keeps organization A settings isolated from organization B", async () => {
    const inputB = Object.assign(new SaveEmailIntegrationDto(), {
      senderName: "Org B Mail",
      fromEmail: "org-b@example.test",
      host: "127.0.0.2",
      port: 465,
      secure: true,
      username: "org-b-user",
      password: "org-b-password",
    });
    await tenantContext.run(ownerB, () =>
      controller.saveEmail(inputB, {
        authUserId: ownerB.userId,
      } as never),
    );

    const statusA = await tenantContext.run(ownerA, () => controller.status());
    expect(statusA.email.config).toMatchObject({
      host: "127.0.0.1",
      username: "smtp-user",
    });
    expect(JSON.stringify(statusA)).not.toContain("127.0.0.2");
  });

  it("uses the mock mailer for test-email endpoint calls", async () => {
    const input = Object.assign(new TestEmailIntegrationDto(), {
      to: "recipient@example.test",
    });
    const result = await tenantContext.run(ownerA, () =>
      controller.testEmail(input, {
        authUserId: ownerA.userId,
      } as never),
    );

    expect(result.ok).toBe(true);
    expect(mailerSend).toHaveBeenCalledWith(
      expect.objectContaining({
        host: "127.0.0.1",
        fromEmail: "owner@example.test",
      }),
      expect.objectContaining({
        to: "recipient@example.test",
        subject: expect.stringContaining("Oak Tree Homes"),
      }),
    );
  });

  it("returns 403 when integrations.manage is absent", async () => {
    const policy = {
      can: jest.fn().mockResolvedValue(false),
    };
    const guard = new PermissionGuard(
      new Reflector(),
      policy as unknown as PolicyService,
    );
    const request = {
      authUserId: ownerA.userId,
      tenantContext: ownerA,
      params: {},
    };
    const context = {
      getHandler: () => IntegrationsController.prototype.saveEmail,
      getClass: () => IntegrationsController,
      switchToHttp: () => ({
        getRequest: () => request,
      }),
    } as unknown as ExecutionContext;

    await expect(guard.canActivate(context)).rejects.toMatchObject({
      status: 403,
      response: { code: "FORBIDDEN" },
    });
  });

  it("rejects private SMTP hosts unless private SMTP is explicitly allowed", async () => {
    process.env.COMMUNICATIONS_ALLOW_PRIVATE_SMTP = "false";
    for (const host of ["127.0.0.1", "169.254.169.254"]) {
      const input = Object.assign(new SaveEmailIntegrationDto(), {
        senderName: "Local Mail Catcher",
        fromEmail: "local@example.test",
        host,
        port: 1025,
        secure: false,
        username: "catcher",
        password: "catcher-password",
      });

      await expect(
        tenantContext.run(ownerA, () =>
          controller.saveEmail(input, {
            authUserId: ownerA.userId,
          } as never),
        ),
      ).rejects.toMatchObject({
        status: 400,
        response: { code: "VALIDATION_FAILED" },
      });
    }

    process.env.COMMUNICATIONS_ALLOW_PRIVATE_SMTP = "true";
    const input = Object.assign(new SaveEmailIntegrationDto(), {
      senderName: "Local Mail Catcher",
      fromEmail: "local@example.test",
      host: "127.0.0.1",
      port: 1025,
      secure: false,
      username: "catcher",
      password: "catcher-password",
    });
    await expect(
      tenantContext.run(ownerA, () =>
        controller.saveEmail(input, {
          authUserId: ownerA.userId,
        } as never),
      ),
    ).resolves.toMatchObject({
      config: { host: "127.0.0.1", port: 1025 },
    });
  });
});
