import 'reflect-metadata';
import { randomUUID } from 'node:crypto';
import { AllocationStatus, LedgerDirection, LedgerEntryType } from "../prisma/generated-prisma";
import { PrismaService } from '../prisma/prisma.service';

const testDatabaseUrl = process.env.TEST_DATABASE_URL;
const describeIntegration = testDatabaseUrl ? describe : describe.skip;

describeIntegration('Financial and allocation PostgreSQL invariants', () => {
  let prisma: PrismaService | undefined;
  let organizationId: string;
  let bedId: string;
  let tenantIds: string[];

  beforeAll(async () => {
    if (!testDatabaseUrl) {
      throw new Error('TEST_DATABASE_URL is required for this integration suite');
    }
    const databaseName = decodeURIComponent(
      new URL(testDatabaseUrl).pathname.replace(/^\/+/, ''),
    );
    if (!/(^|[_-])test($|[_-])/i.test(databaseName)) {
      throw new Error(
        'TEST_DATABASE_URL must point to a dedicated database with "test" in its name',
      );
    }

    process.env.DATABASE_URL = testDatabaseUrl;
    prisma = new PrismaService();
    await prisma.$connect();

    const suffix = randomUUID();
    const organization = await prisma.organization.create({
      data: {
        name: `Database invariants ${suffix}`,
        slug: `database-invariants-${suffix}`,
      },
      select: { id: true },
    });
    organizationId = organization.id;

    const property = await prisma.property.create({
      data: {
        organizationId,
        name: `Invariant property ${suffix}`,
      },
      select: { id: true },
    });
    const building = await prisma.building.create({
      data: {
        organizationId,
        propertyId: property.id,
        name: `Invariant building ${suffix}`,
      },
      select: { id: true },
    });
    const floor = await prisma.floor.create({
      data: {
        organizationId,
        buildingId: building.id,
        name: `Invariant floor ${suffix}`,
      },
      select: { id: true },
    });
    const room = await prisma.room.create({
      data: {
        organizationId,
        floorId: floor.id,
        name: `Invariant room ${suffix}`,
        capacity: 2,
      },
      select: { id: true },
    });
    const bed = await prisma.bed.create({
      data: {
        organizationId,
        roomId: room.id,
        name: `Invariant bed ${suffix}`,
        monthlyRentPaise: 100000n,
        depositAmountPaise: 50000n,
      },
      select: { id: true },
    });
    bedId = bed.id;

    tenantIds = await Promise.all(
      ['One', 'Two'].map(async (name) => {
        const tenant = await prisma!.tenant.create({
          data: {
            organizationId,
            propertyId: property.id,
            firstName: 'Invariant',
            lastName: name,
          },
          select: { id: true },
        });
        return tenant.id;
      }),
    );
  });

  afterAll(async () => {
    if (!prisma || !organizationId) return;
    try {
      await prisma.allocation.deleteMany({ where: { organizationId } });
      await prisma.tenant.deleteMany({ where: { organizationId } });
      const bed = await prisma.bed.findUnique({
        where: { id: bedId },
        select: { roomId: true },
      });
      if (bed) {
        const room = await prisma.room.findUnique({
          where: { id: bed.roomId },
          select: { floorId: true },
        });
        await prisma.bed.delete({ where: { id: bedId } });
        if (room) {
          const floor = await prisma.floor.findUnique({
            where: { id: room.floorId },
            select: { buildingId: true },
          });
          await prisma.room.delete({ where: { id: bed.roomId } });
          if (floor) {
            const building = await prisma.building.findUnique({
              where: { id: floor.buildingId },
              select: { propertyId: true },
            });
            await prisma.floor.delete({ where: { id: room.floorId } });
            if (building) {
              await prisma.building.delete({
                where: { id: floor.buildingId },
              });
              await prisma.property.delete({
                where: { id: building.propertyId },
              });
            }
          }
        }
      }
      await prisma.organization.delete({ where: { id: organizationId } });
    } finally {
      await prisma.$disconnect();
    }
  });

  it('rejects overlapping active allocations through the PostgreSQL exclusion constraint', async () => {
    if (!prisma || tenantIds.length !== 2) {
      throw new Error('Integration fixtures were not created');
    }
    const startedAt = new Date('2026-01-01T00:00:00.000Z');
    await expect(
      prisma.$transaction(async (transaction) => {
        await transaction.allocation.create({
          data: {
            organizationId,
            tenantId: tenantIds[0],
            bedId,
            status: AllocationStatus.ACTIVE,
            startedAt,
          },
        });
        await transaction.allocation.create({
          data: {
            organizationId,
            tenantId: tenantIds[1],
            bedId,
            status: AllocationStatus.ACTIVE,
            startedAt: new Date('2026-01-02T00:00:00.000Z'),
          },
        });
      }),
    ).rejects.toThrow(/Allocation_active_bed_no_overlap/);
  });

  it.each(['UPDATE', 'DELETE'])(
    'rejects %s on the append-only ledger table',
    async (operation) => {
      if (!prisma) throw new Error('Prisma is not connected');
      const suffix = randomUUID();
      const mutation =
        operation === 'UPDATE'
          ? prisma.$transaction(async (transaction) => {
              const entry = await transaction.ledgerEntry.create({
                data: {
                  organizationId,
                  type: LedgerEntryType.ADJUSTMENT,
                  direction: LedgerDirection.IN,
                  amountPaise: 100n,
                  razorpayPaymentId: `pay-${suffix}`,
                },
              });
              await transaction.$executeRaw`
                UPDATE "LedgerEntry" SET "reason" = 'changed' WHERE "id" = ${entry.id}
              `;
            })
          : prisma.$transaction(async (transaction) => {
              const entry = await transaction.ledgerEntry.create({
                data: {
                  organizationId,
                  type: LedgerEntryType.ADJUSTMENT,
                  direction: LedgerDirection.IN,
                  amountPaise: 100n,
                  razorpayPaymentId: `pay-${suffix}`,
                },
              });
              await transaction.$executeRaw`
                DELETE FROM "LedgerEntry" WHERE "id" = ${entry.id}
              `;
            });
      await expect(mutation).rejects.toThrow();
    },
  );

  it.each(['UPDATE', 'DELETE'])(
    'rejects %s on the append-only payment table',
    async (operation) => {
      if (!prisma) throw new Error('Prisma is not connected');
      const suffix = randomUUID();
      const mutation = prisma.$transaction(async (transaction) => {
        const invoice = await transaction.invoice.create({
          data: {
            organizationId,
            number: `payment-invariant-${suffix}`,
            subtotalPaise: 100n,
            totalPaise: 100n,
          },
        });
        const payment = await transaction.payment.create({
          data: {
            organizationId,
            invoiceId: invoice.id,
            amountPaise: 100n,
            provider: 'test',
          },
        });
        if (operation === 'UPDATE') {
          await transaction.payment.update({
            where: { id: payment.id },
            data: { amountPaise: 200n },
          });
        } else {
          await transaction.payment.delete({ where: { id: payment.id } });
        }
      });
      await expect(mutation).rejects.toThrow();
    },
  );

  it.each(['UPDATE', 'DELETE'])(
    'rejects %s on the append-only receipt table',
    async (operation) => {
      if (!prisma) throw new Error('Prisma is not connected');
      const mutation = prisma.$transaction(async (transaction) => {
        const ledgerEntry = await transaction.ledgerEntry.create({
          data: {
            organizationId,
            type: LedgerEntryType.ADJUSTMENT,
            direction: LedgerDirection.IN,
            amountPaise: 100n,
          },
        });
        const receipt = await transaction.receipt.create({
          data: {
            organizationId,
            ledgerEntryId: ledgerEntry.id,
            number: BigInt(Date.now()),
            documentType: 'ADJUSTMENT',
          },
        });
        if (operation === 'UPDATE') {
          await transaction.receipt.update({
            where: { id: receipt.id },
            data: { number: receipt.number + 1n },
          });
        } else {
          await transaction.receipt.delete({ where: { id: receipt.id } });
        }
      });
      await expect(mutation).rejects.toThrow();
    },
  );

  it('rejects refunds without an original payment', async () => {
    if (!prisma) throw new Error('Prisma is not connected');
    const suffix = randomUUID();
    const mutation = prisma.$transaction(async (transaction) => {
      await transaction.refund.create({
        data: {
          organizationId,
          paymentId: `missing-payment-${suffix}`,
          amountPaise: 100n,
          reason: 'Must reference the original payment',
        },
      });
    });

    await expect(mutation).rejects.toThrow();
  });

  it.each(['UPDATE', 'DELETE'])(
    'rejects %s on the append-only provider-event table',
    async (operation) => {
      if (!prisma) throw new Error('Prisma is not connected');
      const suffix = randomUUID();
      const mutation =
        operation === 'UPDATE'
          ? prisma.$transaction(async (transaction) => {
              const event = await transaction.providerEvent.create({
                data: {
                  organizationId,
                  eventId: `evt-${suffix}`,
                  eventType: 'payment.captured',
                  rawPayload: { event: 'payment.captured' },
                  signatureVerified: true,
                },
              });
              await transaction.$executeRaw`
                UPDATE "ProviderEvent" SET "eventType" = 'changed' WHERE "id" = ${event.id}
              `;
            })
          : prisma.$transaction(async (transaction) => {
              const event = await transaction.providerEvent.create({
                data: {
                  organizationId,
                  eventId: `evt-${suffix}`,
                  eventType: 'payment.captured',
                  rawPayload: { event: 'payment.captured' },
                  signatureVerified: true,
                },
              });
              await transaction.$executeRaw`
                DELETE FROM "ProviderEvent" WHERE "id" = ${event.id}
              `;
            });
      await expect(mutation).rejects.toThrow();
    },
  );

  it('rejects duplicate webhook event IDs and Razorpay payment IDs', async () => {
    if (!prisma) throw new Error('Prisma is not connected');
    const suffix = randomUUID();
    await expect(
      prisma.$transaction(async (transaction) => {
        await transaction.providerEvent.create({
          data: {
            organizationId,
            eventId: `evt-duplicate-${suffix}`,
            eventType: 'payment.captured',
            rawPayload: { event: 'payment.captured' },
            signatureVerified: true,
          },
        });
        await transaction.providerEvent.create({
          data: {
            organizationId,
            eventId: `evt-duplicate-${suffix}`,
            eventType: 'payment.captured',
            rawPayload: { event: 'payment.captured' },
            signatureVerified: true,
          },
        });
      }),
    ).rejects.toThrow();

    await expect(
      prisma.$transaction(async (transaction) => {
        for (let index = 0; index < 2; index += 1) {
          await transaction.ledgerEntry.create({
            data: {
              organizationId,
              type: LedgerEntryType.PAYMENT,
              direction: LedgerDirection.IN,
              amountPaise: 100n,
              razorpayPaymentId: `pay-duplicate-${suffix}`,
            },
          });
        }
      }),
    ).rejects.toThrow();
  });
});
