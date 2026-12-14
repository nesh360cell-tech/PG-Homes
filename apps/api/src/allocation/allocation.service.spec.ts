import "reflect-metadata";
import { AllocationService } from "./allocation.service";
import { PrismaService } from "../prisma/prisma.service";
import { TenantContextService } from "../tenant/tenant-context.service";
import { PolicyService } from "../authorization/policy.service";
import { AllocationListQueryDto } from "./dto/allocation-list.dto";
import {
  NotificationChannel,
  NotificationType,
} from "../prisma/generated-prisma";

describe("AllocationService", () => {
  const context = {
    userId: "manager-a",
    membershipId: "membership-a",
    roleId: "role-manager",
    organizationId: "org-a",
    roleKey: "manager",
    propertyIds: ["property-a"],
  };
  const bed = {
    id: "bed-a",
    monthlyRentPaise: 100000n,
    depositAmountPaise: 50000n,
    room: {
      floor: {
        building: { property: { id: "property-a" } },
      },
    },
  };
  const billing = {
    createAllocationInvoices: jest.fn().mockResolvedValue(undefined),
    finalizeAllocationRent: jest.fn().mockResolvedValue(0n),
    createDepositSettlementDraft: jest
      .fn()
      .mockResolvedValue({ id: "settlement-a" }),
  };

  it("lists allocation history scoped to the session organization and property", async () => {
    const prisma = {
      allocation: {
        findMany: jest.fn().mockResolvedValue([]),
        count: jest.fn().mockResolvedValue(0),
      },
    };
    const policy = { can: jest.fn().mockResolvedValue(true) };
    const service = new AllocationService(
      prisma as unknown as PrismaService,
      {
        current: () => ({
          ...context,
          roleKey: "owner_admin",
          propertyIds: [],
        }),
      } as unknown as TenantContextService,
      policy as unknown as PolicyService,
      billing as never,
    );

    await service.list(
      { page: 2, limit: 5, propertyId: "property-a" } as AllocationListQueryDto,
      "owner-a",
    );

    expect(prisma.allocation.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          organizationId: "org-a",
          bed: expect.objectContaining({
            is: expect.objectContaining({
              room: expect.objectContaining({
                is: expect.objectContaining({
                  floor: expect.objectContaining({
                    is: expect.objectContaining({
                      building: {
                        is: { propertyId: { in: ["property-a"] } },
                      },
                    }),
                  }),
                }),
              }),
            }),
          }),
        }),
        skip: 5,
        take: 5,
        include: expect.objectContaining({
          bed: expect.objectContaining({
            select: expect.objectContaining({
              room: expect.objectContaining({
                select: expect.objectContaining({ capacity: true }),
              }),
            }),
          }),
        }),
      }),
    );
    expect(policy.can).toHaveBeenCalledWith(
      "owner-a",
      "allocation.read",
      expect.objectContaining({ propertyId: "property-a" }),
    );
  });

  it("creates an allocation using only the organization from the session", async () => {
    const transaction = {
      bed: { findFirst: jest.fn().mockResolvedValue(bed) },
      tenant: { findFirst: jest.fn().mockResolvedValue({ id: "tenant-a" }) },
      allocation: {
        findFirst: jest.fn().mockResolvedValue(null),
        create: jest.fn().mockResolvedValue({ id: "allocation-a" }),
        count: jest.fn().mockResolvedValue(0),
      },
    };
    const prisma = {
      bed: { findFirst: jest.fn().mockResolvedValue(bed) },
      tenant: { findFirst: jest.fn().mockResolvedValue({ id: "tenant-a" }) },
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    };
    const service = new AllocationService(
      prisma as unknown as PrismaService,
      { current: () => context } as unknown as TenantContextService,
      { can: jest.fn().mockResolvedValue(true) } as unknown as PolicyService,
      billing as never,
    );

    await expect(
      service.create({ tenantId: "tenant-a", bedId: "bed-a" }, "manager-a"),
    ).resolves.toMatchObject({ id: "allocation-a" });
    expect(transaction.allocation.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          organizationId: "org-a",
          tenantId: "tenant-a",
          bedId: "bed-a",
        }),
      }),
    );
    expect(transaction.tenant.findFirst).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({ organizationId: "org-a" }),
      }),
    );
  });

  it("enqueues welcome once for the tenant's first allocation and never on rollback", async () => {
    const allocationResult = {
      id: "allocation-a",
      tenantId: "tenant-a",
      startedAt: new Date("2027-01-01T00:00:00.000Z"),
      expectedMoveOutDate: null,
      tenant: {
        id: "tenant-a",
        firstName: "Tenant",
        lastName: "One",
        email: "tenant@example.test",
      },
      organization: { name: "Oak Tree Homes" },
      bed: {
        id: "bed-a",
        name: "Bed 1",
        room: {
          name: "Room 1",
          floor: {
            building: {
              propertyId: "property-a",
              property: { name: "Oak House" },
            },
          },
        },
      },
    };
    const transaction = {
      bed: { findFirst: jest.fn().mockResolvedValue(bed) },
      tenant: { findFirst: jest.fn().mockResolvedValue({ id: "tenant-a" }) },
      allocation: {
        count: jest.fn().mockResolvedValueOnce(0).mockResolvedValueOnce(1),
        findFirst: jest.fn().mockResolvedValue(null),
        create: jest.fn().mockResolvedValue(allocationResult),
      },
    };
    const prisma = {
      bed: { findFirst: jest.fn().mockResolvedValue(bed) },
      tenant: { findFirst: jest.fn().mockResolvedValue({ id: "tenant-a" }) },
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    };
    const notifications = { enqueue: jest.fn().mockResolvedValue({}) };
    const billingWithInvoice = {
      ...billing,
      createAllocationInvoices: jest.fn().mockResolvedValue("invoice-a"),
    };
    const service = new AllocationService(
      prisma as unknown as PrismaService,
      { current: () => context } as unknown as TenantContextService,
      { can: jest.fn().mockResolvedValue(true) } as unknown as PolicyService,
      billingWithInvoice as never,
      notifications as never,
    );

    await service.create({ tenantId: "tenant-a", bedId: "bed-a" }, "manager-a");
    await service.create({ tenantId: "tenant-a", bedId: "bed-a" }, "manager-a");

    const welcomeCalls = notifications.enqueue.mock.calls.filter(
      ([input]) => input.type === NotificationType.TENANT_WELCOME,
    );
    expect(welcomeCalls).toHaveLength(1);
    expect(welcomeCalls[0][0]).toMatchObject({
      channel: NotificationChannel.EMAIL,
      idempotencyKey: "TENANT_WELCOME:EMAIL:tenant-a",
    });

    const rollbackNotifications = { enqueue: jest.fn() };
    const rollbackTransaction = {
      bed: { findFirst: jest.fn().mockResolvedValue(bed) },
      tenant: { findFirst: jest.fn().mockResolvedValue({ id: "tenant-a" }) },
      allocation: {
        count: jest.fn().mockResolvedValue(0),
        findFirst: jest.fn().mockResolvedValue(null),
        create: jest.fn().mockRejectedValue(new Error("rollback")),
      },
    };
    const rollbackPrisma = {
      bed: { findFirst: jest.fn().mockResolvedValue(bed) },
      tenant: { findFirst: jest.fn().mockResolvedValue({ id: "tenant-a" }) },
      $transaction: jest.fn(
        (operation: (tx: typeof rollbackTransaction) => Promise<unknown>) =>
          operation(rollbackTransaction),
      ),
    };
    const rollbackService = new AllocationService(
      rollbackPrisma as unknown as PrismaService,
      { current: () => context } as unknown as TenantContextService,
      { can: jest.fn().mockResolvedValue(true) } as unknown as PolicyService,
      billingWithInvoice as never,
      rollbackNotifications as never,
    );
    await expect(
      rollbackService.create(
        { tenantId: "tenant-a", bedId: "bed-a" },
        "manager-a",
      ),
    ).rejects.toThrow("rollback");
    expect(rollbackNotifications.enqueue).not.toHaveBeenCalled();
  });

  it("hides a bed outside the actor property scope", async () => {
    const foreignBed = {
      id: "bed-foreign",
      room: {
        floor: {
          building: { property: { id: "property-b" } },
        },
      },
    };
    const prisma = {
      bed: { findFirst: jest.fn().mockResolvedValue(foreignBed) },
      $transaction: jest.fn(),
    };
    const policy = { can: jest.fn().mockResolvedValue(false) };
    const service = new AllocationService(
      prisma as unknown as PrismaService,
      { current: () => context } as unknown as TenantContextService,
      policy as unknown as PolicyService,
      billing as never,
    );

    await expect(
      service.create(
        { tenantId: "tenant-a", bedId: "bed-foreign" },
        "manager-a",
      ),
    ).rejects.toMatchObject({ status: 404 });
    expect(policy.can).toHaveBeenCalledWith(
      "manager-a",
      "allocation.create",
      expect.objectContaining({
        propertyId: "property-b",
        tenantContext: context,
      }),
    );
    expect(prisma.$transaction).not.toHaveBeenCalled();
  });

  it("rechecks that an intake bed is still vacant before allocating it", async () => {
    const transaction = {
      bed: { findFirst: jest.fn().mockResolvedValue(bed) },
      tenant: { findFirst: jest.fn().mockResolvedValue({ id: "tenant-a" }) },
      allocation: {
        findFirst: jest
          .fn()
          .mockResolvedValueOnce(null)
          .mockResolvedValueOnce({ id: "allocation-existing" }),
        create: jest.fn(),
      },
    };
    const service = new AllocationService(
      {} as PrismaService,
      { current: () => context } as unknown as TenantContextService,
      { can: jest.fn().mockResolvedValue(true) } as unknown as PolicyService,
      billing as never,
    );

    await expect(
      service.createForIntake(
        transaction as never,
        { tenantId: "tenant-a", bedId: "bed-a" },
        "manager-a",
        "property-a",
        new Date(),
      ),
    ).rejects.toMatchObject({ status: 409 });
    expect(transaction.allocation.create).not.toHaveBeenCalled();
  });

  it("ends allocation history and audits the move-out in the same transaction", async () => {
    const activeAllocation = {
      id: "allocation-a",
      organizationId: "org-a",
      tenantId: "tenant-a",
      bedId: "bed-a",
      startedAt: new Date("2025-01-01T00:00:00.000Z"),
      endedAt: null,
      rentAmountPaise: 100000n,
      depositAmountPaise: 50000n,
      tenant: {
        id: "tenant-a",
        userId: "resident-a",
        propertyId: "property-a",
      },
      bed,
    };
    const transaction = {
      allocation: {
        findFirst: jest.fn().mockResolvedValue({
          id: "allocation-a",
          tenantId: "tenant-a",
          bedId: "bed-a",
          tenant: {
            userId: "resident-a",
            propertyId: "property-a",
            isActive: true,
          },
        }),
        updateMany: jest.fn().mockResolvedValue({ count: 1 }),
      },
      tenant: { updateMany: jest.fn().mockResolvedValue({ count: 1 }) },
      userMembership: { updateMany: jest.fn().mockResolvedValue({ count: 1 }) },
      auditEvent: { create: jest.fn().mockResolvedValue({}) },
    };
    const prisma = {
      allocation: {
        findFirst: jest.fn().mockResolvedValue(activeAllocation),
      },
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    };
    const policy = { can: jest.fn().mockResolvedValue(true) };
    const service = new AllocationService(
      prisma as unknown as PrismaService,
      { current: () => context } as unknown as TenantContextService,
      policy as unknown as PolicyService,
      billing as never,
    );

    await expect(
      service.moveOut(
        { tenantId: "tenant-a", reason: "Lease ended" },
        "manager-a",
      ),
    ).resolves.toMatchObject({
      tenantId: "tenant-a",
      allocationId: "allocation-a",
      movedOutAt: expect.any(Date),
    });
    expect(policy.can).toHaveBeenCalledWith(
      "manager-a",
      "allocation.move_out_settle",
      expect.objectContaining({
        propertyId: "property-a",
        tenantContext: context,
      }),
    );
    expect(transaction.allocation.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          id: "allocation-a",
          organizationId: "org-a",
        }),
        data: expect.objectContaining({
          status: "SETTLEMENT_PENDING",
          reason: "Lease ended",
        }),
      }),
    );
    expect(transaction.tenant.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: { id: "tenant-a", organizationId: "org-a", isActive: true },
        data: { isActive: false },
      }),
    );
    expect(transaction.auditEvent.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          organizationId: "org-a",
          actorUserId: "manager-a",
          action: "allocation.move_out",
          entityId: "allocation-a",
          reason: "Lease ended",
        }),
      }),
    );
    expect(billing.createDepositSettlementDraft).toHaveBeenCalledWith(
      transaction,
      expect.objectContaining({ id: "allocation-a" }),
      "manager-a",
      "Lease ended",
      0n,
    );
  });
});
