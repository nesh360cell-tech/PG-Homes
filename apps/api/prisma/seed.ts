import * as argon2 from "argon2";
import { resolve } from "node:path";
import { config } from "dotenv";
import { PrismaClient } from "../src/prisma/generated-prisma";
import { createPrismaAdapter } from "../src/prisma/create-prisma-adapter";
import {
  DEFAULT_ROLE_PERMISSIONS,
  PERMISSION_CATALOG,
  PermissionKey,
} from "../src/authorization/permission-catalog";

config({ path: resolve(__dirname, "../../.env") });
config();

const prisma = new PrismaClient({ adapter: createPrismaAdapter() });

const defaultRoles: Array<{
  key: string;
  name: string;
  permissions: readonly PermissionKey[];
}> = [
    {
      key: "super_admin",
      name: "Super Admin",
      permissions: DEFAULT_ROLE_PERMISSIONS.super_admin,
    },
    {
      key: "owner_admin",
      name: "Owner/Admin",
      permissions: DEFAULT_ROLE_PERMISSIONS.owner_admin,
    },
    {
      key: "manager",
      name: "Manager/Warden",
      permissions: DEFAULT_ROLE_PERMISSIONS.manager,
    },
    {
      key: "finance",
      name: "Finance",
      permissions: DEFAULT_ROLE_PERMISSIONS.finance,
    },
    {
      key: "ops",
      name: "Operations",
      permissions: DEFAULT_ROLE_PERMISSIONS.ops,
    },
    {
      key: "resident",
      name: "Resident",
      permissions: DEFAULT_ROLE_PERMISSIONS.resident,
    },
    {
      key: "public",
      name: "Public",
      permissions: DEFAULT_ROLE_PERMISSIONS.public,
    },
  ];

async function main(): Promise<void> {
  for (const key of PERMISSION_CATALOG) {
    await prisma.permission.upsert({
      where: { key },
      update: {},
      create: {
        key,
        description: `Permission: ${key}`,
      },
    });
  }

  await prisma.plan.upsert({
    where: { key: "starter" },
    update: {},
    create: {
      key: "starter",
      name: "Starter",
      description: "Default starter plan",
      pricePaise: 0n,
      currency: "INR",
      interval: "monthly",
      isActive: true,
    },
  });

  for (const role of defaultRoles) {
    const existingRole = await prisma.role.findFirst({
      where: { organizationId: null, key: role.key },
    });
    const savedRole = existingRole
      ? await prisma.role.update({
        where: { id: existingRole.id },
        data: { name: role.name, isSystem: true },
      })
      : await prisma.role.create({
        data: {
          key: role.key,
          name: role.name,
          isSystem: true,
          organizationId: null,
        },
      });

    await prisma.rolePermission.deleteMany({ where: { roleId: savedRole.id } });
    await prisma.rolePermission.createMany({
      data: await Promise.all(
        role.permissions.map(async (key) => {
          const permission = await prisma.permission.findUniqueOrThrow({
            where: { key },
          });
          return {
            organizationId: null,
            roleId: savedRole.id,
            permissionId: permission.id,
          };
        }),
      ),
      skipDuplicates: true,
    });
  }

  const email = process.env.SUPER_ADMIN_EMAIL ?? "admin@example.com";
  const password = process.env.SUPER_ADMIN_PASSWORD;
  if (password) {
    const passwordHash = await argon2.hash(password, {
      type: argon2.argon2id,
    });
    await prisma.user.upsert({
      where: { email },
      update: {
        isSuperAdmin: true,
        isActive: true,
        emailVerifiedAt: new Date(),
        passwordHash,
      },
      create: {
        email,
        name: "Super Admin",
        passwordHash,
        isSuperAdmin: true,
        isActive: true,
        emailVerifiedAt: new Date(),
      },
    });
  }

  if (process.env.SEED_DEMO_DATA === "true") {
    await seedDemoOrganization();
  }
}

async function seedDemoOrganization(): Promise<void> {
  const demoOwnerEmail = "owner@hostel-demo.local";
  const demoOwnerPassword = "HostelDemo2026!";
  const demoSuperAdminEmail = "superadmin@hostel-demo.local";
  await prisma.user.upsert({
    where: { email: demoSuperAdminEmail },
    update: {
      name: "Demo Super Admin",
      passwordHash: await argon2.hash(demoOwnerPassword, {
        type: argon2.argon2id,
      }),
      isSuperAdmin: true,
      isActive: true,
      emailVerifiedAt: new Date(),
    },
    create: {
      email: demoSuperAdminEmail,
      name: "Demo Super Admin",
      passwordHash: await argon2.hash(demoOwnerPassword, {
        type: argon2.argon2id,
      }),
      isSuperAdmin: true,
      isActive: true,
      emailVerifiedAt: new Date(),
    },
  });
  const owner = await prisma.user.upsert({
    where: { email: demoOwnerEmail },
    update: {
      name: "Demo Owner",
      passwordHash: await argon2.hash(demoOwnerPassword, {
        type: argon2.argon2id,
      }),
      isActive: true,
      emailVerifiedAt: new Date(),
    },
    create: {
      email: demoOwnerEmail,
      name: "Demo Owner",
      passwordHash: await argon2.hash(demoOwnerPassword, {
        type: argon2.argon2id,
      }),
      isActive: true,
      emailVerifiedAt: new Date(),
    },
  });
  const organization = await prisma.organization.upsert({
    where: { slug: "hostel-demo" },
    update: { name: "Hostel Demo Organization", isActive: true },
    create: { name: "Hostel Demo Organization", slug: "hostel-demo" },
  });
  const ownerRole = await prisma.role.findFirst({
    where: { organizationId: null, key: "owner_admin" },
    select: { id: true },
  });
  if (!ownerRole) throw new Error("The system owner/admin role was not seeded");

  const membership = await prisma.userMembership.upsert({
    where: {
      organizationId_userId: {
        organizationId: organization.id,
        userId: owner.id,
      },
    },
    update: { roleId: ownerRole.id, isActive: true },
    create: {
      organizationId: organization.id,
      userId: owner.id,
      roleId: ownerRole.id,
    },
  });

  const properties = [
    {
      id: "demo-property-central",
      name: "OAK TREE HOMES WOMENS PG",
      address: "OAK TREE HOMES WOMENS PG",
    },
    {
      id: "demo-property-garden",
      name: "OAK TREE HOMES MENS PG",
      address: "OAK TREE HOMES MENS PG",
    },
  ] as const;
  for (const property of properties) {
    const savedProperty = await prisma.property.upsert({
      where: { id: property.id },
      update: {
        organizationId: organization.id,
        name: property.name,
        address: property.address,
        isActive: true,
      },
      create: {
        id: property.id,
        organizationId: organization.id,
        name: property.name,
        address: property.address,
        isActive: true,
      },
    });
    await prisma.propertyAssignment.upsert({
      where: {
        organizationId_propertyId_membershipId: {
          organizationId: organization.id,
          propertyId: savedProperty.id,
          membershipId: membership.id,
        },
      },
      update: { userId: owner.id },
      create: {
        organizationId: organization.id,
        propertyId: savedProperty.id,
        membershipId: membership.id,
        userId: owner.id,
      },
    });
  }

  const demoAccounts = [
    {
      email: "manager@hostel-demo.local",
      name: "Demo Manager",
      roleKey: "manager",
      propertyIds: properties.map(({ id }) => id),
    },
    {
      email: "finance@hostel-demo.local",
      name: "Demo Finance",
      roleKey: "finance",
      propertyIds: properties.map(({ id }) => id),
    },
    {
      email: "ops@hostel-demo.local",
      name: "Demo Operations",
      roleKey: "ops",
      propertyIds: properties.map(({ id }) => id),
    },
    {
      email: "resident@hostel-demo.local",
      name: "Aanya Sharma",
      roleKey: "resident",
      propertyIds: [properties[0].id],
    },
  ] as const;
  const demoPasswordHash = await argon2.hash(demoOwnerPassword, {
    type: argon2.argon2id,
  });
  const demoAccountUserIds = new Map<string, string>();
  for (const account of demoAccounts) {
    const user = await prisma.user.upsert({
      where: { email: account.email },
      update: {
        name: account.name,
        passwordHash: demoPasswordHash,
        isActive: true,
        isSuperAdmin: false,
        emailVerifiedAt: new Date(),
      },
      create: {
        email: account.email,
        name: account.name,
        passwordHash: demoPasswordHash,
        isActive: true,
        emailVerifiedAt: new Date(),
      },
    });
    const role = await prisma.role.findFirst({
      where: { organizationId: null, key: account.roleKey },
      select: { id: true },
    });
    if (!role) {
      throw new Error(`The system ${account.roleKey} role was not seeded`);
    }

    const accountMembership = await prisma.userMembership.upsert({
      where: {
        organizationId_userId: {
          organizationId: organization.id,
          userId: user.id,
        },
      },
      update: { roleId: role.id, isActive: true },
      create: {
        organizationId: organization.id,
        userId: user.id,
        roleId: role.id,
      },
    });
    await prisma.propertyAssignment.deleteMany({
      where: { membershipId: accountMembership.id },
    });
    await prisma.propertyAssignment.createMany({
      data: account.propertyIds.map((propertyId) => ({
        organizationId: organization.id,
        propertyId,
        membershipId: accountMembership.id,
        userId: user.id,
      })),
    });
    demoAccountUserIds.set(account.roleKey, user.id);
  }
  const demoResidentUserId = demoAccountUserIds.get("resident");
  if (!demoResidentUserId) {
    throw new Error("The demo resident account was not seeded");
  }

  const inventory = [
    {
      propertyId: properties[0].id,
      buildingId: "demo-building-central",
      firstFloorId: "demo-floor-central",
      legacyRoomIds: ["demo-room-central-101", "demo-room-central-102"],
      idPrefix: "demo-womens",
      buildingName: "Main Building",
      roomCounts: [8, 8, 8, 8, 8, 8],
    },
    {
      propertyId: properties[1].id,
      buildingId: "demo-building-garden",
      firstFloorId: "demo-floor-garden",
      legacyRoomIds: ["demo-room-garden-201", "demo-room-garden-202"],
      idPrefix: "demo-mens",
      buildingName: "Main Building",
      roomCounts: [8, 8, 8, 8, 8, 4],
    },
  ] as const;
  const beds: Array<{
    id: string;
    roomId: string;
    propertyId: string;
    name: string;
    rentPaise: bigint;
    depositPaise: bigint;
  }> = [];
  for (const propertyInventory of inventory) {
    const building = await prisma.building.upsert({
      where: { id: propertyInventory.buildingId },
      update: {
        organizationId: organization.id,
        propertyId: propertyInventory.propertyId,
        name: propertyInventory.buildingName,
        isActive: true,
      },
      create: {
        id: propertyInventory.buildingId,
        organizationId: organization.id,
        propertyId: propertyInventory.propertyId,
        name: propertyInventory.buildingName,
      },
    });
    for (let floorNumber = 1; floorNumber <= propertyInventory.roomCounts.length; floorNumber++) {
      const floorId =
        floorNumber === 1
          ? propertyInventory.firstFloorId
          : `${propertyInventory.idPrefix}-floor-${floorNumber}`;
      const floorName = `Floor ${floorNumber}`;
      const floor = await prisma.floor.upsert({
        where: { id: floorId },
        update: {
          organizationId: organization.id,
          buildingId: building.id,
          name: floorName,
          level: floorNumber,
          isActive: true,
        },
        create: {
          id: floorId,
          organizationId: organization.id,
          buildingId: building.id,
          name: floorName,
          level: floorNumber,
        },
      });
      for (
        let roomNumber = 1;
        roomNumber <= propertyInventory.roomCounts[floorNumber - 1];
        roomNumber++
      ) {
        const roomId =
          floorNumber === 1 && roomNumber <= propertyInventory.legacyRoomIds.length
            ? propertyInventory.legacyRoomIds[roomNumber - 1]
            : `${propertyInventory.idPrefix}-room-${floorNumber}-${roomNumber}`;
        const roomName = `${floorNumber}${String(roomNumber).padStart(2, "0")}`;
        const bedCount = (floorNumber + roomNumber) % 2 === 0 ? 3 : 4;
        const room = await prisma.room.upsert({
          where: { id: roomId },
          update: {
            organizationId: organization.id,
            floorId: floor.id,
            name: roomName,
            capacity: bedCount,
            amenities: ["Wi-Fi", "Study desk"],
            isActive: true,
          },
          create: {
            id: roomId,
            organizationId: organization.id,
            floorId: floor.id,
            name: roomName,
            capacity: bedCount,
            amenities: ["Wi-Fi", "Study desk"],
          },
        });
        for (let bedIndex = 1; bedIndex <= bedCount; bedIndex++) {
          const legacyRoomIndex = propertyInventory.legacyRoomIds.findIndex(
            (legacyRoomId) => legacyRoomId === roomId,
          );
          const baseRentPaise =
            propertyInventory.propertyId === properties[0].id ? 850000 : 780000;
          const rentPaise = BigInt(
            legacyRoomIndex >= 0
              ? baseRentPaise + legacyRoomIndex * 50000
              : baseRentPaise + floorNumber * 5000 + roomNumber * 2000,
          );
          const bedName = `Bed ${bedIndex}`;
          const bedId = `${roomId}-bed-${bedIndex}`;
          const bed = await prisma.bed.upsert({
            where: { roomId_name: { roomId: room.id, name: bedName } },
            update: {
              monthlyRentPaise: rentPaise,
              depositAmountPaise: rentPaise * 2n,
              isActive: true,
            },
            create: {
              id: bedId,
              organizationId: organization.id,
              roomId: room.id,
              name: bedName,
              monthlyRentPaise: rentPaise,
              depositAmountPaise: rentPaise * 2n,
            },
          });
          beds.push({
            id: bed.id,
            roomId: room.id,
            propertyId: propertyInventory.propertyId,
            name: bed.name,
            rentPaise,
            depositPaise: rentPaise * 2n,
          });
        }
      }
    }
  }

  const demoTenants = [
    {
      id: "demo-tenant-aanya",
      firstName: "Aanya",
      lastName: "Sharma",
      email: "aanya.demo@hostel.local",
      phone: "+919876500101",
      propertyId: properties[0].id,
      userId: demoResidentUserId,
    },
    {
      id: "demo-tenant-rohan",
      firstName: "Rohan",
      lastName: "Mehta",
      email: "rohan.demo@hostel.local",
      phone: "+919876500102",
      propertyId: properties[0].id,
      userId: null,
    },
    {
      id: "demo-tenant-priya",
      firstName: "Priya",
      lastName: "Nair",
      email: "priya.demo@hostel.local",
      phone: "+919876500103",
      propertyId: properties[1].id,
      userId: null,
    },
    {
      id: "demo-tenant-arjun",
      firstName: "Arjun",
      lastName: "Rao",
      email: "arjun.demo@hostel.local",
      phone: "+919876500104",
      propertyId: properties[1].id,
      userId: null,
    },
  ] as const;
  for (const tenant of demoTenants) {
    await prisma.tenant.upsert({
      where: { id: tenant.id },
      update: {
        ...tenant,
        organizationId: organization.id,
        isActive: true,
      },
      create: { ...tenant, organizationId: organization.id },
    });
  }

  const demoBed = (roomId: string, name: string) => {
    const bed = beds.find((candidate) =>
      candidate.roomId === roomId && candidate.name === name,
    );
    if (!bed) throw new Error(`Missing demo bed ${roomId}/${name}`);
    return bed;
  };
  const allocations = [
    {
      id: "demo-allocation-aanya",
      tenantId: demoTenants[0].id,
      bed: demoBed(inventory[0].legacyRoomIds[0], "Bed 1"),
      startedAt: new Date("2026-07-01T00:00:00.000Z"),
    },
    {
      id: "demo-allocation-rohan",
      tenantId: demoTenants[1].id,
      bed: demoBed(inventory[0].legacyRoomIds[1], "Bed 1"),
      startedAt: new Date("2026-08-01T00:00:00.000Z"),
    },
    {
      id: "demo-allocation-priya",
      tenantId: demoTenants[2].id,
      bed: demoBed(inventory[1].legacyRoomIds[0], "Bed 1"),
      startedAt: new Date("2026-09-01T00:00:00.000Z"),
    },
  ] as const;
  for (const allocation of allocations) {
    const existing = await prisma.allocation.findUnique({
      where: { id: allocation.id },
      select: { id: true },
    });
    if (!existing) {
      await prisma.allocation.create({
        data: {
          id: allocation.id,
          organizationId: organization.id,
          tenantId: allocation.tenantId,
          bedId: allocation.bed.id,
          status: "ACTIVE",
          startedAt: allocation.startedAt,
          rentAmountPaise: allocation.bed.rentPaise,
          depositAmountPaise: allocation.bed.depositPaise,
        },
      });
    }
  }

  const invoiceFixtures = [
    {
      id: "demo-invoice-rent-aanya",
      allocation: allocations[0],
      number: "DEMO-2026-001",
      kind: "RENT",
      status: "PAID",
      amountPaise: allocations[0].bed.rentPaise,
      description: "Monthly rent - July 2026",
      dueAt: new Date("2026-07-05T00:00:00.000Z"),
    },
    {
      id: "demo-invoice-rent-rohan",
      allocation: allocations[1],
      number: "DEMO-2026-002",
      kind: "RENT",
      status: "PAID",
      amountPaise: allocations[1].bed.rentPaise,
      description: "Monthly rent - August 2026",
      dueAt: new Date("2026-08-05T00:00:00.000Z"),
    },
    {
      id: "demo-invoice-rent-priya",
      allocation: allocations[2],
      number: "DEMO-2026-003",
      kind: "RENT",
      status: "OVERDUE",
      amountPaise: allocations[2].bed.rentPaise,
      description: "Monthly rent - September 2026",
      dueAt: new Date("2026-09-05T00:00:00.000Z"),
    },
    {
      id: "demo-invoice-deposit-aanya",
      allocation: allocations[0],
      number: "DEMO-2026-004",
      kind: "DEPOSIT",
      status: "ISSUED",
      amountPaise: allocations[0].bed.depositPaise,
      description: "Security deposit",
      dueAt: new Date("2026-07-05T00:00:00.000Z"),
    },
  ] as const;
  for (const fixture of invoiceFixtures) {
    const existing = await prisma.invoice.findUnique({
      where: { id: fixture.id },
      select: { id: true },
    });
    if (!existing) {
      await prisma.invoice.create({
        data: {
          id: fixture.id,
          organizationId: organization.id,
          tenantId: fixture.allocation.tenantId,
          allocationId: fixture.allocation.id,
          number: fixture.number,
          kind: fixture.kind,
          status: fixture.status,
          subtotalPaise: fixture.amountPaise,
          taxPaise: 0n,
          totalPaise: fixture.amountPaise,
          dueAt: fixture.dueAt,
          issuedAt: fixture.allocation.startedAt,
        },
      });
    }
    const invoiceLineId = `${fixture.id}-line`;
    const existingLine = await prisma.invoiceLine.findUnique({
      where: { id: invoiceLineId },
      select: { id: true },
    });
    if (!existingLine) {
      await prisma.invoiceLine.create({
        data: {
          id: invoiceLineId,
          organizationId: organization.id,
          invoiceId: fixture.id,
          allocationId: fixture.allocation.id,
          description: fixture.description,
          unitPricePaise: fixture.amountPaise,
          amountPaise: fixture.amountPaise,
        },
      });
    }
  }

  const paymentFixtures = [
    {
      id: "demo-payment-aanya",
      invoiceId: invoiceFixtures[0].id,
      amountPaise: invoiceFixtures[0].amountPaise,
      provider: "cash",
      providerRef: "DEMO-CASH-001",
      reason: "Seeded local demo cash payment",
    },
    {
      id: "demo-payment-rohan",
      invoiceId: invoiceFixtures[1].id,
      amountPaise: invoiceFixtures[1].amountPaise,
      provider: "bank",
      providerRef: "DEMO-BANK-002",
      reason: "Seeded local demo bank payment",
    },
  ] as const;
  for (const payment of paymentFixtures) {
    const existingPayment = await prisma.payment.findUnique({
      where: { id: payment.id },
      select: { id: true },
    });
    if (!existingPayment) {
      await prisma.payment.create({
        data: {
          id: payment.id,
          organizationId: organization.id,
          invoiceId: payment.invoiceId,
          amountPaise: payment.amountPaise,
          provider: payment.provider,
          providerRef: payment.providerRef,
          status: "PAID",
          paidAt: new Date("2026-10-01T12:00:00.000Z"),
        },
      });
    }

    const ledgerEntryId = `${payment.id}-ledger`;
    const existingLedgerEntry = await prisma.ledgerEntry.findUnique({
      where: { id: ledgerEntryId },
      select: { id: true },
    });
    if (!existingLedgerEntry) {
      await prisma.ledgerEntry.create({
        data: {
          id: ledgerEntryId,
          organizationId: organization.id,
          invoiceId: payment.invoiceId,
          paymentId: payment.id,
          type: "PAYMENT",
          direction: "IN",
          amountPaise: payment.amountPaise,
          reason: payment.reason,
          createdByUserId: owner.id,
        },
      });
    }

    await prisma.$transaction(async (transaction) => {
      const receipt = await transaction.receipt.findUnique({
        where: { ledgerEntryId },
        select: { id: true },
      });
      if (receipt) return;
      const updatedOrganization = await transaction.organization.update({
        where: { id: organization.id },
        data: { nextReceiptNumber: { increment: 1n } },
        select: { nextReceiptNumber: true },
      });
      await transaction.receipt.create({
        data: {
          organizationId: organization.id,
          ledgerEntryId,
          number: updatedOrganization.nextReceiptNumber - 1n,
          documentType: "PAYMENT",
        },
      });
    });

    const auditEventId = `${payment.id}-audit`;
    const existingAuditEvent = await prisma.auditEvent.findUnique({
      where: { id: auditEventId },
      select: { id: true },
    });
    if (!existingAuditEvent) {
      const invoiceFixture = invoiceFixtures.find(
        (invoice) => invoice.id === payment.invoiceId,
      );
      if (!invoiceFixture) {
        throw new Error(`Missing demo invoice fixture for ${payment.id}`);
      }
      await prisma.auditEvent.create({
        data: {
          id: auditEventId,
          organizationId: organization.id,
          propertyId: invoiceFixture.allocation.bed.propertyId,
          actorUserId: owner.id,
          action: "payment.recorded",
          entityType: "Payment",
          entityId: payment.id,
          reason: payment.reason,
          metadata: {
            invoiceId: payment.invoiceId,
            amountPaise: payment.amountPaise.toString(),
            method: payment.provider.toUpperCase(),
          },
        },
      });
    }
  }

  if (
    !(await prisma.complaint.findUnique({
      where: { id: "demo-complaint-water" },
      select: { id: true },
    }))
  ) {
    await prisma.$transaction(async (transaction) => {
      const sequence = await transaction.organization.update({
        where: { id: organization.id },
        data: { nextComplaintTicketNumber: { increment: 1 } },
        select: { nextComplaintTicketNumber: true },
      });
      await transaction.complaint.create({
        data: {
          id: "demo-complaint-water",
          organizationId: organization.id,
          propertyId: properties[0].id,
          tenantId: demoTenants[0].id,
          ticketNumber: sequence.nextComplaintTicketNumber - 1,
          category: "Maintenance",
          priority: "HIGH",
          subject: "Hot water not available",
          description: "The shower on the first floor has no hot water.",
          status: "OPEN",
        },
      });
      await transaction.complaintMessage.create({
        data: {
          organizationId: organization.id,
          complaintId: "demo-complaint-water",
          createdByUserId: owner.id,
          body: "The shower on the first floor has no hot water.",
        },
      });
    });
  }
  if (
    !(await prisma.visitor.findUnique({
      where: { id: "demo-visitor-parent" },
      select: { id: true },
    }))
  ) {
    await prisma.visitor.create({
      data: {
        id: "demo-visitor-parent",
        organizationId: organization.id,
        propertyId: properties[0].id,
        tenantId: demoTenants[0].id,
        name: "Kavita Sharma",
        phone: "+919876500201",
        purpose: "Family visit",
        expectedAt: new Date("2026-11-29T10:00:00.000Z"),
        status: "EXPECTED",
      },
    });
  }
  if (
    !(await prisma.notice.findUnique({
      where: { id: "demo-notice-maintenance" },
      select: { id: true },
    }))
  ) {
    await prisma.notice.create({
      data: {
        id: "demo-notice-maintenance",
        organizationId: organization.id,
        propertyId: properties[1].id,
        title: "Water tank maintenance",
        body: "Water supply may be interrupted from 10:00 to 12:00 on Saturday.",
        publishedAt: new Date("2026-11-20T09:00:00.000Z"),
      },
    });
  }
  if (
    !(await prisma.expense.findUnique({
      where: { id: "demo-expense-plumbing" },
      select: { id: true },
    }))
  ) {
    await prisma.expense.create({
      data: {
        id: "demo-expense-plumbing",
        organizationId: organization.id,
        propertyId: properties[0].id,
        description: "Common bathroom plumbing repair",
        category: "Maintenance",
        amountPaise: 420000n,
        status: "APPROVED",
        incurredAt: new Date("2026-11-18T00:00:00.000Z"),
      },
    });
  }

  const seedAuditId = "demo-seed-audit";
  const existingSeedAudit = await prisma.auditEvent.findUnique({
    where: { id: seedAuditId },
    select: { id: true },
  });
  if (!existingSeedAudit) {
    await prisma.auditEvent.create({
      data: {
        id: seedAuditId,
        organizationId: organization.id,
        propertyId: properties[0].id,
        actorUserId: owner.id,
        action: "demo.seeded",
        entityType: "Organization",
        entityId: organization.id,
        reason: "Created local demo data",
        metadata: { propertyCount: 2, tenantCount: demoTenants.length },
      },
    });
  }
}

main()
  .catch((error: unknown) => {
    console.error(error);
    process.exitCode = 1;
  })
  .finally(async () => {
    await prisma.$disconnect();
  });
