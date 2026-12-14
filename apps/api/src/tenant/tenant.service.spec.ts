import "reflect-metadata";
import { TenantService } from "./tenant.service";
import { PrismaService } from "../prisma/prisma.service";
import { RedisService } from "../redis/redis.service";
import { EmailVerificationService } from "../auth/email-verification.service";
import { TenantContextService } from "./tenant-context.service";
import { PolicyService } from "../authorization/policy.service";

describe("TenantService", () => {
  const residentContext = {
    userId: "resident-user",
    membershipId: "resident-membership",
    roleId: "resident-role",
    organizationId: "org-a",
    roleKey: "resident",
    propertyIds: ["property-a"],
  };

  it("limits resident profile reads to the authenticated tenant link", async () => {
    const resident = {
      id: "tenant-a",
      organizationId: "org-a",
      propertyId: "property-a",
      userId: "resident-user",
      firstName: "Resident",
      lastName: "One",
    };
    const prisma = {
      tenant: { findFirst: jest.fn().mockResolvedValue(resident) },
    };
    const policy = { can: jest.fn().mockResolvedValue(true) };
    const service = new TenantService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      {} as EmailVerificationService,
      { current: () => residentContext } as unknown as TenantContextService,
      policy as unknown as PolicyService,
    );

    await expect(service.get("tenant-a", "resident-user")).resolves.toEqual({
      ...resident,
      hasGovernmentIdDocument: false,
    });
    expect(prisma.tenant.findFirst).toHaveBeenCalledWith({
      where: {
        id: "tenant-a",
        organizationId: "org-a",
        userId: "resident-user",
      },
    });
    expect(policy.can).toHaveBeenCalledWith(
      "resident-user",
      "tenant.read",
      expect.objectContaining({
        propertyId: "property-a",
        recordState: { ownerUserId: "resident-user" },
        tenantContext: residentContext,
      }),
    );
  });

  it("returns 404 when a resident requests another tenant ID", async () => {
    const prisma = {
      tenant: { findFirst: jest.fn().mockResolvedValue(null) },
    };
    const policy = { can: jest.fn() };
    const service = new TenantService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      {} as EmailVerificationService,
      { current: () => residentContext } as unknown as TenantContextService,
      policy as unknown as PolicyService,
    );

    await expect(
      service.get("tenant-from-another-user", "resident-user"),
    ).rejects.toMatchObject({ status: 404 });
    expect(policy.can).not.toHaveBeenCalled();
  });

  it("omits government ID document URLs without tenant.idproof.read", async () => {
    const tenant = {
      id: "tenant-a",
      propertyId: "property-a",
      firstName: "Resident",
      lastName: "One",
      governmentIdDocumentUrl: "https://drive.google.com/file/d/id-proof/view",
    };
    const prisma = {
      tenant: { findFirst: jest.fn().mockResolvedValue(tenant) },
    };
    const policy = {
      can: jest.fn().mockResolvedValueOnce(true).mockResolvedValueOnce(false),
    };
    const service = new TenantService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      {} as EmailVerificationService,
      { current: () => residentContext } as unknown as TenantContextService,
      policy as unknown as PolicyService,
    );

    await expect(service.get("tenant-a", "resident-user")).resolves.toEqual({
      id: "tenant-a",
      propertyId: "property-a",
      firstName: "Resident",
      lastName: "One",
    });

    expect(policy.can).toHaveBeenCalledWith(
      "resident-user",
      "tenant.idproof.read",
      expect.any(Object),
    );
  });

  it("returns only an ID proof presence flag with tenant.idproof.read", async () => {
    const tenant = {
      id: "tenant-a",
      propertyId: "property-a",
      firstName: "Resident",
      lastName: "One",
      governmentIdDocumentUrl: "https://drive.google.com/file/d/id-proof/view",
    };
    const prisma = {
      tenant: { findFirst: jest.fn().mockResolvedValue(tenant) },
    };
    const policy = {
      can: jest.fn().mockResolvedValueOnce(true).mockResolvedValueOnce(true),
    };
    const service = new TenantService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      {} as EmailVerificationService,
      { current: () => residentContext } as unknown as TenantContextService,
      policy as unknown as PolicyService,
    );

    await expect(service.get("tenant-a", "resident-user")).resolves.toEqual({
      id: "tenant-a",
      propertyId: "property-a",
      firstName: "Resident",
      lastName: "One",
      hasGovernmentIdDocument: true,
    });
  });

  it("audits and returns the ID proof URL only with permission", async () => {
    const ownerContext = {
      ...residentContext,
      userId: "owner-a",
      roleKey: "owner_admin",
      propertyIds: [] as string[],
    };
    const prisma = {
      tenant: {
        findFirst: jest.fn().mockResolvedValue({
          id: "tenant-a",
          propertyId: "property-a",
          governmentIdDocumentUrl:
            "https://drive.google.com/file/d/id-proof/view",
        }),
      },
      auditEvent: { create: jest.fn().mockResolvedValue({}) },
    };
    const policy = { can: jest.fn().mockResolvedValue(true) };
    const service = new TenantService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      {} as EmailVerificationService,
      { current: () => ownerContext } as unknown as TenantContextService,
      policy as unknown as PolicyService,
    );

    await expect(
      service.openGovernmentIdDocument("tenant-a", "owner-a"),
    ).resolves.toEqual({
      url: "https://drive.google.com/file/d/id-proof/view",
    });
    expect(prisma.auditEvent.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          action: "tenant.idproof.opened",
          entityId: "tenant-a",
        }),
      }),
    );
    const auditData = prisma.auditEvent.create.mock.calls[0][0].data;
    expect(auditData).not.toHaveProperty("metadata");
    expect(JSON.stringify(auditData)).not.toContain("drive.google.com");
  });

  it("returns 404 and does not audit ID proof access without permission", async () => {
    const ownerContext = {
      ...residentContext,
      userId: "owner-a",
      roleKey: "owner_admin",
      propertyIds: [] as string[],
    };
    const prisma = {
      tenant: {
        findFirst: jest.fn().mockResolvedValue({
          id: "tenant-a",
          propertyId: "property-a",
          governmentIdDocumentUrl:
            "https://drive.google.com/file/d/id-proof/view",
        }),
      },
      auditEvent: { create: jest.fn() },
    };
    const policy = { can: jest.fn().mockResolvedValue(false) };
    const service = new TenantService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      {} as EmailVerificationService,
      { current: () => ownerContext } as unknown as TenantContextService,
      policy as unknown as PolicyService,
    );

    await expect(
      service.openGovernmentIdDocument("tenant-a", "owner-a"),
    ).rejects.toMatchObject({ status: 404 });
    expect(prisma.auditEvent.create).not.toHaveBeenCalled();
  });

  it("returns the authenticated resident profile and server-selected current allocation", async () => {
    const currentAllocation = {
      id: "allocation-a",
      status: "ACTIVE",
      bed: { name: "A", room: { name: "101" } },
    };
    const profile = {
      id: "tenant-a",
      propertyId: "property-a",
      firstName: "Resident",
      lastName: "One",
      property: { id: "property-a", name: "House A", address: null },
      allocations: [currentAllocation],
    };
    const prisma = {
      tenant: { findFirst: jest.fn().mockResolvedValue(profile) },
    };
    const policy = { can: jest.fn().mockResolvedValue(true) };
    const service = new TenantService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      {} as EmailVerificationService,
      { current: () => residentContext } as unknown as TenantContextService,
      policy as unknown as PolicyService,
    );

    await expect(service.getMyProfile("resident-user")).resolves.toEqual({
      id: "tenant-a",
      propertyId: "property-a",
      firstName: "Resident",
      lastName: "One",
      property: { id: "property-a", name: "House A", address: null },
      currentAllocation,
    });
    expect(prisma.tenant.findFirst).toHaveBeenCalledWith(
      expect.objectContaining({
        where: {
          organizationId: "org-a",
          userId: "resident-user",
          isActive: true,
          propertyId: { not: null },
        },
        select: expect.objectContaining({
          allocations: expect.objectContaining({
            where: expect.objectContaining({
              status: "ACTIVE",
              startedAt: { lte: expect.any(Date) },
            }),
          }),
        }),
      }),
    );
    expect(policy.can).toHaveBeenCalledWith(
      "resident-user",
      "tenant.read",
      expect.objectContaining({
        propertyId: "property-a",
        recordState: { ownerUserId: "resident-user" },
        tenantContext: residentContext,
      }),
    );
  });

  it("sends a reminder only for an unpaid rent invoice in the tenant's property and audits it", async () => {
    const resident = {
      id: "tenant-a",
      propertyId: "property-a",
      email: "resident@example.test",
      firstName: "Resident",
      lastName: "One",
    };
    const invoice = {
      id: "invoice-a",
      number: "INV-001",
      dueAt: new Date("2026-04-01T00:00:00.000Z"),
      allocationId: "allocation-a",
    };
    const prisma = {
      tenant: { findFirst: jest.fn().mockResolvedValue(resident) },
      invoice: { findFirst: jest.fn().mockResolvedValue(invoice) },
      auditEvent: { create: jest.fn().mockResolvedValue({}) },
      organization: {
        findFirst: jest.fn().mockResolvedValue({ name: "Oak Tree Homes" }),
      },
    };
    const email = {
      sendRentPaymentReminder: jest.fn().mockResolvedValue(undefined),
    };
    const policy = { can: jest.fn().mockResolvedValue(true) };
    const notifications = { enqueue: jest.fn().mockResolvedValue({}) };
    const integrations = {
      getUsableEmailSettings: jest.fn().mockResolvedValue({}),
    };
    const service = new TenantService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      email as unknown as EmailVerificationService,
      { current: () => residentContext } as unknown as TenantContextService,
      policy as unknown as PolicyService,
      notifications as never,
      integrations as never,
    );

    await expect(
      service.sendPaymentReminder(
        "tenant-a",
        { invoiceId: "invoice-a" },
        "owner-user",
      ),
    ).resolves.toEqual({ tenantId: "tenant-a", invoiceId: "invoice-a" });

    expect(policy.can).toHaveBeenCalledWith(
      "owner-user",
      "invoice.manage",
      expect.objectContaining({
        propertyId: "property-a",
        tenantContext: residentContext,
      }),
    );
    expect(prisma.invoice.findFirst).toHaveBeenCalledWith({
      where: {
        id: "invoice-a",
        organizationId: "org-a",
        tenantId: "tenant-a",
        kind: "RENT",
        status: { in: ["ISSUED", "PARTIALLY_PAID", "OVERDUE"] },
        allocation: {
          is: {
            tenantId: "tenant-a",
            bed: {
              is: {
                room: {
                  is: {
                    floor: {
                      is: {
                        building: {
                          is: { propertyId: "property-a" },
                        },
                      },
                    },
                  },
                },
              },
            },
          },
        },
      },
      select: {
        id: true,
        number: true,
        dueAt: true,
        allocationId: true,
      },
    });
    expect(notifications.enqueue).toHaveBeenCalledWith(
      expect.objectContaining({
        organizationId: "org-a",
        tenantId: "tenant-a",
        invoiceId: "invoice-a",
        allocationId: "allocation-a",
        idempotencyKey: expect.stringContaining("MANUAL_REMINDER"),
      }),
    );
    expect(prisma.auditEvent.create).toHaveBeenCalledWith({
      data: {
        organizationId: "org-a",
        propertyId: "property-a",
        actorUserId: "owner-user",
        action: "tenant.payment_reminder.sent",
        entityType: "Tenant",
        entityId: "tenant-a",
        reason: "Sent rent payment reminder",
        metadata: { invoiceId: "invoice-a", invoiceNumber: "INV-001" },
      },
    });
  });

  it("does not send a payment reminder without invoice.manage for the tenant property", async () => {
    const prisma = {
      tenant: {
        findFirst: jest.fn().mockResolvedValue({
          id: "tenant-a",
          propertyId: "property-a",
          email: "resident@example.test",
          firstName: "Resident",
          lastName: "One",
        }),
      },
      invoice: { findFirst: jest.fn() },
      auditEvent: { create: jest.fn() },
    };
    const email = { sendRentPaymentReminder: jest.fn() };
    const policy = { can: jest.fn().mockResolvedValue(false) };
    const service = new TenantService(
      prisma as unknown as PrismaService,
      {} as RedisService,
      email as unknown as EmailVerificationService,
      { current: () => residentContext } as unknown as TenantContextService,
      policy as unknown as PolicyService,
    );

    await expect(
      service.sendPaymentReminder(
        "tenant-a",
        { invoiceId: "invoice-a" },
        "manager-user",
      ),
    ).rejects.toMatchObject({ status: 404 });
    expect(prisma.invoice.findFirst).not.toHaveBeenCalled();
    expect(email.sendRentPaymentReminder).not.toHaveBeenCalled();
    expect(prisma.auditEvent.create).not.toHaveBeenCalled();
  });
});
