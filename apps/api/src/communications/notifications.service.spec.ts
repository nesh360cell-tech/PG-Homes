import "reflect-metadata";
import {
  NotificationChannel,
  NotificationStatus,
  NotificationType,
  Prisma,
} from "../prisma/generated-prisma";
import { NotificationsService } from "./notifications.service";

describe("NotificationsService", () => {
  const context = {
    userId: "owner-a",
    membershipId: "membership-a",
    roleId: "role-owner",
    organizationId: "org-a",
    roleKey: "owner_admin",
    propertyIds: [],
  };

  it("uses the unique key to enqueue only one job for duplicate calls", async () => {
    const row = {
      id: "notification-a",
      organizationId: "org-a",
      idempotencyKey: "TENANT_WELCOME:EMAIL:tenant-a",
    };
    const uniqueError = new Prisma.PrismaClientKnownRequestError(
      "Unique constraint",
      {
        code: "P2002",
        clientVersion: "test",
      },
    );
    const prisma = {
      notificationLog: {
        create: jest
          .fn()
          .mockResolvedValueOnce(row)
          .mockRejectedValueOnce(uniqueError),
        findFirst: jest.fn().mockResolvedValue(row),
      },
    };
    const queue = { add: jest.fn().mockResolvedValue({}) };
    const service = new NotificationsService(
      prisma as never,
      { current: () => context } as never,
      queue as never,
    );
    const input = {
      organizationId: "org-a",
      propertyId: "property-a",
      tenantId: "tenant-a",
      channel: NotificationChannel.EMAIL,
      type: NotificationType.TENANT_WELCOME,
      idempotencyKey: "TENANT_WELCOME:EMAIL:tenant-a",
      payload: {
        recipient: "tenant@example.test",
        templateName: "tenant-welcome",
        params: { tenantName: "Tenant" },
      },
    };

    await expect(service.enqueue(input)).resolves.toMatchObject({
      id: "notification-a",
    });
    await expect(service.enqueue(input)).resolves.toMatchObject({
      id: "notification-a",
    });

    expect(prisma.notificationLog.create).toHaveBeenCalledTimes(2);
    expect(prisma.notificationLog.findFirst).toHaveBeenCalledTimes(1);
    expect(queue.add).toHaveBeenCalledTimes(1);
  });

  it("retries the same failed row and queues it only once", async () => {
    const current = {
      id: "notification-a",
      organizationId: "org-a",
      propertyId: "property-a",
      status: NotificationStatus.FAILED,
      idempotencyKey: "RENT_REMINDER:EMAIL:invoice-a:3",
    };
    const updated = {
      ...current,
      status: NotificationStatus.QUEUED,
      attempts: 0,
    };
    const prisma = {
      notificationLog: {
        findFirst: jest.fn().mockResolvedValue(current),
        update: jest.fn().mockResolvedValue(updated),
      },
      auditEvent: { create: jest.fn().mockResolvedValue({}) },
    };
    const queue = { add: jest.fn().mockResolvedValue({}) };
    const service = new NotificationsService(
      prisma as never,
      { current: () => context } as never,
      queue as never,
    );

    await expect(
      service.retry("notification-a", "owner-a"),
    ).resolves.toMatchObject({
      id: "notification-a",
      status: NotificationStatus.QUEUED,
    });

    expect(prisma.notificationLog.update).toHaveBeenCalledWith(
      expect.objectContaining({
        where: { id: "notification-a" },
        data: expect.objectContaining({
          status: NotificationStatus.QUEUED,
          attempts: 0,
          retriedByUserId: "owner-a",
        }),
      }),
    );
    expect(queue.add).toHaveBeenCalledTimes(1);
    expect("create" in prisma.notificationLog).toBe(false);
  });
});
