import "reflect-metadata";
import { randomUUID } from "node:crypto";
import { ExecutionContext } from "@nestjs/common";
import { Reflector } from "@nestjs/core";
import { PermissionGuard } from "../authorization/permission.guard";
import { PolicyService } from "../authorization/policy.service";
import { REQUIRE_PERMISSION_METADATA } from "../authorization/require-permission.decorator";
import {
  NotificationChannel,
  NotificationStatus,
  NotificationType,
} from "../prisma/generated-prisma";
import { PrismaService } from "../prisma/prisma.service";
import {
  TenantContextService,
  TenantContextValue,
} from "../tenant/tenant-context.service";
import { NotificationLogQueryDto } from "./dto/notification-log.dto";
import { NotificationLogController } from "./logs/notification-log.controller";
import { NotificationLogService } from "./logs/notification-log.service";

const testDatabaseUrl = process.env.TEST_DATABASE_URL;
const describeIntegration = testDatabaseUrl ? describe : describe.skip;

describeIntegration("Notification log PostgreSQL integration", () => {
  let prisma: PrismaService | undefined;
  let tenantContext: TenantContextService;
  let service: NotificationLogService;
  let organizationIds: string[];
  let propertyIds: string[];
  let userIds: string[];
  let ownerA: TenantContextValue;
  let managerA: TenantContextValue;
  let ownerB: TenantContextValue;
  const can = jest.fn();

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
    prisma = new PrismaService();
    await prisma.$connect();
    tenantContext = new TenantContextService();
    can.mockImplementation(
      (_user, _permission, options: { propertyId?: string }) =>
        Promise.resolve(options.propertyId === propertyIds[0]),
    );
    service = new NotificationLogService(prisma, tenantContext, {
      can,
    } as unknown as PolicyService);

    const suffix = randomUUID();
    const organizations = await Promise.all(
      ["A", "B"].map((name) =>
        prisma!.organization.create({
          data: {
            name: `Notifications ${name} ${suffix}`,
            slug: `notifications-${name.toLowerCase()}-${suffix}`,
          },
          select: { id: true },
        }),
      ),
    );
    organizationIds = organizations.map(({ id }) => id);

    const properties = await Promise.all([
      prisma.property.create({
        data: {
          organizationId: organizationIds[0],
          name: `Property A ${suffix}`,
        },
        select: { id: true },
      }),
      prisma.property.create({
        data: {
          organizationId: organizationIds[0],
          name: `Property A2 ${suffix}`,
        },
        select: { id: true },
      }),
      prisma.property.create({
        data: {
          organizationId: organizationIds[1],
          name: `Property B ${suffix}`,
        },
        select: { id: true },
      }),
    ]);
    propertyIds = properties.map(({ id }) => id);

    const users = await Promise.all(
      organizationIds.map((_, index) =>
        prisma!.user.create({
          data: {
            email: `notifications-owner-${index}-${suffix}@example.test`,
            name: `Notifications Owner ${index}`,
            passwordHash: "not-used-by-this-test",
          },
          select: { id: true },
        }),
      ),
    );
    userIds = users.map(({ id }) => id);

    ownerA = {
      userId: userIds[0],
      membershipId: "notifications-owner-a-membership",
      roleId: "notifications-owner-a-role",
      organizationId: organizationIds[0],
      roleKey: "owner_admin",
      propertyIds: [],
    };
    managerA = {
      ...ownerA,
      userId: "notifications-manager-a",
      membershipId: "notifications-manager-a-membership",
      roleId: "notifications-manager-a-role",
      roleKey: "manager",
      propertyIds: [propertyIds[0]],
    };
    ownerB = {
      ...ownerA,
      userId: userIds[1],
      membershipId: "notifications-owner-b-membership",
      roleId: "notifications-owner-b-role",
      organizationId: organizationIds[1],
    };

    await prisma.notificationLog.createMany({
      data: [
        {
          organizationId: organizationIds[0],
          propertyId: propertyIds[0],
          channel: NotificationChannel.EMAIL,
          type: NotificationType.RENT_REMINDER,
          status: NotificationStatus.QUEUED,
          recipient: "tenant-a@example.test",
          idempotencyKey: "log-a",
        },
        {
          organizationId: organizationIds[0],
          propertyId: propertyIds[1],
          channel: NotificationChannel.EMAIL,
          type: NotificationType.RENT_REMINDER,
          status: NotificationStatus.QUEUED,
          recipient: "tenant-a2@example.test",
          idempotencyKey: "log-a2",
        },
        {
          organizationId: organizationIds[1],
          propertyId: propertyIds[2],
          channel: NotificationChannel.EMAIL,
          type: NotificationType.RENT_REMINDER,
          status: NotificationStatus.QUEUED,
          recipient: "tenant-b@example.test",
          idempotencyKey: "log-b",
        },
      ],
    });
  });

  afterAll(async () => {
    if (!prisma) return;
    try {
      if (organizationIds?.length) {
        await prisma.notificationLog.deleteMany({
          where: { organizationId: { in: organizationIds } },
        });
        await prisma.property.deleteMany({
          where: { id: { in: propertyIds } },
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
    }
  });

  it("enforces property assignment scope and organization isolation", async () => {
    const managerQuery = Object.assign(new NotificationLogQueryDto(), {
      propertyId: propertyIds[0],
      page: 1,
      limit: 20,
    });
    const managerResult = await tenantContext.run(managerA, () =>
      service.list(managerA.userId, managerQuery),
    );
    expect(managerResult.data).toHaveLength(1);
    expect(managerResult.data[0].propertyId).toBe(propertyIds[0]);

    const deniedQuery = Object.assign(new NotificationLogQueryDto(), {
      propertyId: propertyIds[1],
      page: 1,
      limit: 20,
    });
    await expect(
      tenantContext.run(managerA, () =>
        service.list(managerA.userId, deniedQuery),
      ),
    ).rejects.toMatchObject({ status: 404 });

    const ownerAResult = await tenantContext.run(ownerA, () =>
      service.list(ownerA.userId, new NotificationLogQueryDto()),
    );
    expect(ownerAResult.data).toHaveLength(2);
    expect(
      ownerAResult.data.every(
        (row) => row.organizationId === organizationIds[0],
      ),
    ).toBe(true);

    const ownerBResult = await tenantContext.run(ownerB, () =>
      service.list(ownerB.userId, new NotificationLogQueryDto()),
    );
    expect(ownerBResult.data).toHaveLength(1);
    expect(ownerBResult.data[0].organizationId).toBe(organizationIds[1]);
  });

  it("requires notifications.view and notifications.retry on the endpoints", () => {
    const viewRequirement = Reflect.getMetadata(
      REQUIRE_PERMISSION_METADATA,
      NotificationLogController.prototype.list,
    ) as { permission?: string } | undefined;
    const retryRequirement = Reflect.getMetadata(
      REQUIRE_PERMISSION_METADATA,
      NotificationLogController.prototype.retry,
    ) as { permission?: string } | undefined;
    expect(viewRequirement?.permission).toBe("notifications.view");
    expect(retryRequirement?.permission).toBe("notifications.retry");
  });

  it("returns 404 for retry when notifications.retry is absent", async () => {
    const guard = new PermissionGuard(new Reflector(), {
      can: jest.fn().mockResolvedValue(false),
    } as unknown as PolicyService);
    const context = {
      getHandler: () => NotificationLogController.prototype.retry,
      getClass: () => NotificationLogController,
      switchToHttp: () => ({
        getRequest: () => ({
          authUserId: ownerA.userId,
          tenantContext: ownerA,
          params: { id: "notification-a" },
        }),
      }),
    } as unknown as ExecutionContext;

    await expect(guard.canActivate(context)).rejects.toMatchObject({
      status: 404,
      response: { code: "NOT_FOUND" },
    });
  });
});
