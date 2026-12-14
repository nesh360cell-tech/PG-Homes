import { HttpStatus, Injectable, Optional } from "@nestjs/common";
import {
  AllocationStatus,
  NotificationChannel,
  NotificationType,
  Prisma,
} from "../prisma/generated-prisma";
import { AppErrorCode } from "../common/app-error-codes";
import { AppException } from "../common/app-exception";
import { PolicyService } from "../authorization/policy.service";
import { PrismaService } from "../prisma/prisma.service";
import {
  TenantContextService,
  TenantContextValue,
} from "../tenant/tenant-context.service";
import { BillingService } from "../billing/billing.service";
import { paginate } from "../common/pagination";
import {
  CreateAllocationDto,
  MoveOutDto,
  TransferAllocationDto,
  UpdateExpectedMoveOutDto,
} from "./dto/allocation.dto";
import { AllocationListQueryDto } from "./dto/allocation-list.dto";
import { NotificationsService } from "../communications/notifications.service";
import { notificationKey } from "../communications/domain/idempotency";
import { formatIstDate } from "../communications/domain/format";
import { WHATSAPP_TEMPLATES } from "../communications/domain/whatsapp-templates";

type BedProperty = {
  id: string;
  monthlyRentPaise: bigint | null;
  depositAmountPaise: bigint;
  room: {
    floor: {
      building: {
        property: { id: string };
      };
    };
  };
};

@Injectable()
export class AllocationService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
    private readonly policy: PolicyService,
    private readonly billing: BillingService,
    @Optional() private readonly notifications?: NotificationsService,
  ) {}

  async list(query: AllocationListQueryDto, actorUserId: string) {
    const context = this.requireTenant();
    let propertyIds: string[] | undefined;
    if (context.roleKey === "owner_admin") {
      if (
        query.propertyId &&
        !(await this.policy.can(actorUserId, "allocation.read", {
          propertyId: query.propertyId,
          tenantContext: context,
        }))
      ) {
        throw this.notFound();
      }
      if (query.propertyId) propertyIds = [query.propertyId];
    } else {
      const candidates = query.propertyId
        ? [query.propertyId]
        : context.propertyIds;
      propertyIds = (
        await Promise.all(
          candidates.map(async (propertyId) =>
            (await this.policy.can(actorUserId, "allocation.read", {
              propertyId,
              tenantContext: context,
            }))
              ? propertyId
              : null,
          ),
        )
      ).filter((propertyId): propertyId is string => propertyId !== null);
      if (query.propertyId && propertyIds.length === 0) throw this.notFound();
    }

    const where: Prisma.AllocationWhereInput = {
      organizationId: context.organizationId,
      ...(context.roleKey === "resident"
        ? { tenant: { is: { userId: actorUserId } } }
        : {}),
      ...(propertyIds
        ? {
            bed: {
              is: {
                room: {
                  is: {
                    floor: {
                      is: {
                        building: {
                          is: { propertyId: { in: propertyIds } },
                        },
                      },
                    },
                  },
                },
              },
            },
          }
        : {}),
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.allocation.findMany({
          where,
          orderBy: [{ startedAt: "desc" }, { id: "desc" }],
          skip,
          take,
          include: {
            tenant: {
              select: {
                id: true,
                firstName: true,
                lastName: true,
                propertyId: true,
              },
            },
            bed: {
              select: {
                id: true,
                name: true,
                room: {
                  select: {
                    capacity: true,
                    name: true,
                    floor: {
                      select: {
                        name: true,
                        building: {
                          select: { name: true, propertyId: true },
                        },
                      },
                    },
                  },
                },
              },
            },
          },
        }),
      () => this.prisma.allocation.count({ where }),
    );
  }

  async create(input: CreateAllocationDto, actorUserId: string) {
    const context = this.requireTenant();
    const now = new Date();
    const expectedMoveOutDate = input.expectedMoveOutDate
      ? new Date(input.expectedMoveOutDate)
      : null;
    if (expectedMoveOutDate && expectedMoveOutDate < now) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.VALIDATION_FAILED,
        "Expected move-out date cannot be before the move-in date",
      );
    }
    const bed = await this.findActiveBed(
      this.prisma,
      input.bedId,
      context.organizationId,
    );
    if (!bed) throw this.notFound();
    const propertyId = this.propertyIdOf(bed);
    await this.assertPropertyPermission(
      actorUserId,
      context,
      "allocation.create",
      propertyId,
    );
    if (input.depositAmountPaise !== undefined) {
      if (!input.depositOverrideReason) {
        throw new AppException(
          HttpStatus.BAD_REQUEST,
          AppErrorCode.REASON_REQUIRED,
          "A reason is required to override the deposit amount",
        );
      }

      await this.assertPropertyPermission(
        actorUserId,
        context,
        "invoice.manage",
        propertyId,
      );
    } else if (input.depositOverrideReason) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.VALIDATION_FAILED,
        "A deposit override reason requires a deposit amount override",
      );
    }

    await this.requireActiveTenant(
      this.prisma,
      input.tenantId,
      context.organizationId,
      propertyId,
    );

    try {
      const allocation = await this.prisma.$transaction(async (transaction) => {
        const priorAllocationCount = await transaction.allocation.count({
          where: {
            organizationId: context.organizationId,
            tenantId: input.tenantId,
          },
        });
        const currentBed = await this.findActiveBed(
          transaction,
          input.bedId,
          context.organizationId,
        );
        if (!currentBed || this.propertyIdOf(currentBed) !== propertyId) {
          throw this.notFound();
        }
        if (currentBed.monthlyRentPaise === null) {
          throw new AppException(
            HttpStatus.CONFLICT,
            AppErrorCode.VALIDATION_FAILED,
            "Bed rent is not configured",
          );
        }
        await this.requireActiveTenant(
          transaction,
          input.tenantId,
          context.organizationId,
          propertyId,
        );
        const existing = await transaction.allocation.findFirst({
          where: {
            organizationId: context.organizationId,
            tenantId: input.tenantId,
            status: AllocationStatus.ACTIVE,
            startedAt: { lte: now },
            OR: [{ endedAt: null }, { endedAt: { gt: now } }],
          },
          select: { id: true },
        });
        if (existing) throw this.allocationConflict();

        const depositAmountPaise =
          input.depositAmountPaise === undefined
            ? currentBed.depositAmountPaise
            : BigInt(input.depositAmountPaise);
        const allocation = await transaction.allocation.create({
          data: {
            organizationId: context.organizationId,
            tenantId: input.tenantId,
            bedId: input.bedId,
            status: AllocationStatus.ACTIVE,
            startedAt: now,
            expectedMoveOutDate: input.expectedMoveOutDate
              ? new Date(input.expectedMoveOutDate)
              : null,
            rentAmountPaise: currentBed.monthlyRentPaise,
            depositAmountPaise,
          },
          include: {
            tenant: {
              select: {
                id: true,
                firstName: true,
                lastName: true,
                email: true,
                phone: true,
              },
            },
            organization: { select: { name: true } },
            bed: {
              select: {
                id: true,
                name: true,
                room: {
                  select: {
                    name: true,
                    floor: {
                      select: {
                        name: true,
                        building: {
                          select: {
                            name: true,
                            propertyId: true,
                            property: { select: { name: true } },
                          },
                        },
                      },
                    },
                  },
                },
              },
            },
          },
        });
        const rentInvoiceId = await this.billing.createAllocationInvoices(
          transaction,
          allocation,
          depositAmountPaise,
        );
        if (input.depositAmountPaise !== undefined) {
          await transaction.auditEvent.create({
            data: {
              organizationId: context.organizationId,
              propertyId,
              actorUserId,
              action: "allocation.deposit_overridden",
              entityType: "Allocation",
              entityId: allocation.id,
              reason: input.depositOverrideReason!,
              metadata: {
                bedId: input.bedId,
                depositAmountPaise: depositAmountPaise.toString(),
              },
            },
          });
        }
        return Object.assign(allocation, {
          isFirstAllocation: priorAllocationCount === 0,
          rentInvoiceId,
        });
      });
      await this.enqueueAllocationNotifications(
        allocation,
        context.organizationId,
        propertyId,
      );
      return allocation;
    } catch (error) {
      this.mapAllocationConflict(error);
    }
  }

  private async enqueueAllocationNotifications(
    allocation: {
      id: string;
      tenantId: string;
      startedAt: Date;
      expectedMoveOutDate: Date | null;
      isFirstAllocation: boolean;
      rentInvoiceId: string;
      tenant: {
        firstName: string;
        lastName: string;
        email: string | null;
        phone: string | null;
      };
      bed: {
        name: string;
        room: {
          name: string;
          floor: {
            building: {
              propertyId: string;
              property: { name: string };
            };
          };
        };
      };
      organization: { name: string };
    },
    organizationId: string,
    propertyId: string,
  ): Promise<void> {
    if (!this.notifications) return;
    const tenantName =
      `${allocation.tenant.firstName} ${allocation.tenant.lastName}`.trim();
    const propertyName = allocation.bed.room.floor.building.property.name;
    const welcomeParams = {
      tenantName,
      propertyName,
      roomName: allocation.bed.room.name,
      bedName: allocation.bed.name,
      moveInDate: formatIstDate(allocation.startedAt),
    };
    if (allocation.isFirstAllocation && allocation.tenant.email) {
      try {
        await this.notifications.enqueue({
          organizationId,
          propertyId,
          tenantId: allocation.tenantId,
          allocationId: allocation.id,
          channel: NotificationChannel.EMAIL,
          type: NotificationType.TENANT_WELCOME,
          idempotencyKey: notificationKey.tenantWelcome(
            "EMAIL",
            allocation.tenantId,
          ),
          payload: {
            recipient: allocation.tenant.email,
            templateName: "tenant-welcome",
            params: {
              ...welcomeParams,
              expectedMoveOutDate: allocation.expectedMoveOutDate
                ? formatIstDate(allocation.expectedMoveOutDate)
                : null,
              businessName: allocation.organization.name,
            },
          },
        });
      } catch {
        // Email enqueue must not affect allocation creation.
      }
    }
    if (allocation.isFirstAllocation && allocation.tenant.phone) {
      try {
        await this.notifications.enqueue({
          organizationId,
          propertyId,
          tenantId: allocation.tenantId,
          allocationId: allocation.id,
          channel: NotificationChannel.WHATSAPP,
          type: NotificationType.TENANT_WELCOME,
          idempotencyKey: notificationKey.tenantWelcome(
            "WHATSAPP",
            allocation.tenantId,
          ),
          payload: {
            recipient: allocation.tenant.phone,
            templateName: WHATSAPP_TEMPLATES.TENANT_WELCOME.name,
            params: welcomeParams,
          },
        });
      } catch {
        // WhatsApp enqueue must not affect allocation creation.
      }
    }
    if (allocation.tenant.email) {
      try {
        await this.notifications.enqueue({
          organizationId,
          propertyId,
          tenantId: allocation.tenantId,
          invoiceId: allocation.rentInvoiceId,
          allocationId: allocation.id,
          channel: NotificationChannel.EMAIL,
          type: NotificationType.RENT_INVOICE,
          idempotencyKey: notificationKey.rentInvoice(allocation.rentInvoiceId),
          payload: {
            recipient: allocation.tenant.email,
            templateName: "rent-invoice",
            params: {
              tenantName,
              propertyName,
              businessName: allocation.organization.name,
            },
          },
        });
      } catch {
        // Rent invoice email enqueue must not affect allocation creation.
      }
    }
  }

  async updateExpectedMoveOut(
    allocationId: string,
    input: UpdateExpectedMoveOutDto,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    const now = new Date();
    const current = await this.findActiveAllocation(
      this.prisma,
      allocationId,
      context.organizationId,
      now,
    );
    if (!current) throw this.notFound();
    const propertyId = this.propertyIdOf(current.bed);
    await this.assertPropertyPermission(
      actorUserId,
      context,
      "allocation.manage",
      propertyId,
    );
    const expectedMoveOutDate = new Date(input.expectedMoveOutDate);
    if (expectedMoveOutDate < current.startedAt) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.VALIDATION_FAILED,
        "Expected move-out date cannot be before the move-in date",
      );
    }
    return this.prisma.$transaction(async (transaction) => {
      const updated = await transaction.allocation.updateMany({
        where: {
          id: allocationId,
          organizationId: context.organizationId,
          status: AllocationStatus.ACTIVE,
        },
        data: { expectedMoveOutDate },
      });
      if (updated.count !== 1) throw this.notFound();
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          actorUserId,
          action: "allocation.expected_move_out.updated",
          entityType: "Allocation",
          entityId: allocationId,
          reason: input.reason,
          metadata: {
            oldValue: current.expectedMoveOutDate?.toISOString() ?? null,
            newValue: expectedMoveOutDate.toISOString(),
          },
        },
      });
      return transaction.allocation.findFirstOrThrow({
        where: { id: allocationId, organizationId: context.organizationId },
      });
    });
  }

  async createForIntake(
    transaction: Prisma.TransactionClient,
    input: Pick<CreateAllocationDto, "tenantId" | "bedId">,
    actorUserId: string,
    propertyId: string,
    startedAt: Date,
    expectedMoveOutDate?: Date,
  ) {
    const context = this.requireTenant();
    const bed = await this.findActiveBed(
      transaction,
      input.bedId,
      context.organizationId,
    );
    if (!bed || this.propertyIdOf(bed) !== propertyId) {
      throw this.notFound();
    }
    if (expectedMoveOutDate && expectedMoveOutDate < startedAt) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.VALIDATION_FAILED,
        "Expected move-out date cannot be before the move-in date",
      );
    }
    await this.assertPropertyPermission(
      actorUserId,
      context,
      "allocation.create",
      propertyId,
    );
    await this.requireActiveTenant(
      transaction,
      input.tenantId,
      context.organizationId,
      propertyId,
    );

    const now = new Date();
    const tenantAllocation = await transaction.allocation.findFirst({
      where: {
        organizationId: context.organizationId,
        tenantId: input.tenantId,
        status: AllocationStatus.ACTIVE,
        startedAt: { lte: now },
        OR: [{ endedAt: null }, { endedAt: { gt: now } }],
      },
      select: { id: true },
    });
    if (tenantAllocation) throw this.allocationConflict();

    const bedOccupiedNow = await transaction.allocation.findFirst({
      where: {
        organizationId: context.organizationId,
        bedId: input.bedId,
        status: AllocationStatus.ACTIVE,
        startedAt: { lte: now },
        OR: [{ endedAt: null }, { endedAt: { gt: now } }],
      },
      select: { id: true },
    });
    if (bedOccupiedNow) throw this.allocationConflict();

    const overlappingBedAllocation =
      startedAt > now
        ? await transaction.allocation.findFirst({
            where: {
              organizationId: context.organizationId,
              bedId: input.bedId,
              status: AllocationStatus.ACTIVE,
              OR: [{ endedAt: null }, { endedAt: { gt: startedAt } }],
            },
            select: { id: true },
          })
        : null;
    if (overlappingBedAllocation) throw this.allocationConflict();

    if (bed.monthlyRentPaise === null) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.VALIDATION_FAILED,
        "Bed rent is not configured",
      );
    }

    try {
      const priorAllocationCount = await transaction.allocation.count({
        where: {
          organizationId: context.organizationId,
          tenantId: input.tenantId,
        },
      });
      const allocation = await transaction.allocation.create({
        data: {
          organizationId: context.organizationId,
          tenantId: input.tenantId,
          bedId: input.bedId,
          status: AllocationStatus.ACTIVE,
          startedAt,
          expectedMoveOutDate,
          rentAmountPaise: bed.monthlyRentPaise,
          depositAmountPaise: bed.depositAmountPaise,
        },
      });
      const rentInvoiceId = await this.billing.createAllocationInvoices(
        transaction,
        allocation,
        bed.depositAmountPaise,
      );
      return Object.assign(allocation, {
        isFirstAllocation: priorAllocationCount === 0,
        rentInvoiceId,
      });
    } catch (error) {
      this.mapAllocationConflict(error);
    }
  }

  async transfer(
    allocationId: string,
    input: TransferAllocationDto,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    const now = new Date();
    const current = await this.findActiveAllocation(
      this.prisma,
      allocationId,
      context.organizationId,
      now,
    );
    if (!current) throw this.notFound();
    const sourcePropertyId = this.propertyIdOf(current.bed);
    if (
      !current.tenant.isActive ||
      current.tenant.propertyId !== sourcePropertyId
    ) {
      throw this.notFound();
    }
    const expectedMoveOutDate = input.expectedMoveOutDate
      ? new Date(input.expectedMoveOutDate)
      : null;
    if (expectedMoveOutDate && expectedMoveOutDate < now) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.VALIDATION_FAILED,
        "Expected move-out date cannot be before the transfer date",
      );
    }
    const destinationBed = await this.findActiveBed(
      this.prisma,
      input.bedId,
      context.organizationId,
    );
    if (!destinationBed || input.bedId === current.bedId) {
      throw this.notFound();
    }
    const destinationPropertyId = this.propertyIdOf(destinationBed);
    await this.assertPropertyPermission(
      actorUserId,
      context,
      "allocation.transfer",
      sourcePropertyId,
    );
    await this.assertPropertyPermission(
      actorUserId,
      context,
      "allocation.transfer",
      destinationPropertyId,
    );

    try {
      const allocation = await this.prisma.$transaction(async (transaction) => {
        const currentInTransaction = await this.findActiveAllocation(
          transaction,
          allocationId,
          context.organizationId,
          now,
        );
        const destinationInTransaction = await this.findActiveBed(
          transaction,
          input.bedId,
          context.organizationId,
        );
        if (
          !currentInTransaction ||
          !destinationInTransaction ||
          this.propertyIdOf(currentInTransaction.bed) !== sourcePropertyId ||
          this.propertyIdOf(destinationInTransaction) !== destinationPropertyId
        ) {
          throw this.notFound();
        }
        const prepaidRentCreditPaise =
          await this.billing.finalizeAllocationRent(
            transaction,
            currentInTransaction,
            now,
          );

        const ended = await transaction.allocation.updateMany({
          where: {
            id: allocationId,
            organizationId: context.organizationId,
            status: AllocationStatus.ACTIVE,
            startedAt: { lte: now },
            OR: [{ endedAt: null }, { endedAt: { gt: now } }],
          },
          data: {
            status: AllocationStatus.ENDED,
            endedAt: now,
            reason: input.reason,
          },
        });
        if (ended.count !== 1) throw this.allocationConflict();

        const updatedTenant = await transaction.tenant.updateMany({
          where: {
            id: currentInTransaction.tenantId,
            organizationId: context.organizationId,
            propertyId: sourcePropertyId,
            isActive: true,
          },
          data: { propertyId: destinationPropertyId },
        });
        if (updatedTenant.count !== 1) throw this.notFound();
        await this.moveResidentPropertyAssignment(
          transaction,
          currentInTransaction.tenant.userId,
          context.organizationId,
          destinationPropertyId,
        );

        const configuredRent = destinationInTransaction.monthlyRentPaise;
        if (configuredRent === null) {
          throw new AppException(
            HttpStatus.CONFLICT,
            AppErrorCode.VALIDATION_FAILED,
            "Destination bed has no configured rent",
          );
        }
        const depositAmountPaise =
          currentInTransaction.depositAmountPaise >
          destinationInTransaction.depositAmountPaise
            ? currentInTransaction.depositAmountPaise
            : destinationInTransaction.depositAmountPaise;
        const depositTopUp =
          destinationInTransaction.depositAmountPaise >
          currentInTransaction.depositAmountPaise
            ? destinationInTransaction.depositAmountPaise -
              currentInTransaction.depositAmountPaise
            : 0n;
        const allocation = await transaction.allocation.create({
          data: {
            organizationId: context.organizationId,
            tenantId: currentInTransaction.tenantId,
            bedId: input.bedId,
            status: AllocationStatus.ACTIVE,
            startedAt: now,
            expectedMoveOutDate: input.expectedMoveOutDate
              ? new Date(input.expectedMoveOutDate)
              : currentInTransaction.expectedMoveOutDate,
            reason: input.reason,
            rentAmountPaise: configuredRent,
            depositAmountPaise,
          },
          include: {
            tenant: {
              select: {
                id: true,
                firstName: true,
                lastName: true,
                email: true,
                phone: true,
              },
            },
            organization: { select: { name: true } },
            bed: {
              select: {
                id: true,
                name: true,
                room: {
                  select: {
                    name: true,
                    floor: {
                      select: {
                        name: true,
                        building: {
                          select: {
                            name: true,
                            propertyId: true,
                            property: { select: { name: true } },
                          },
                        },
                      },
                    },
                  },
                },
              },
            },
          },
        });
        const rentInvoiceId = await this.billing.createAllocationInvoices(
          transaction,
          allocation,
          depositTopUp,
          prepaidRentCreditPaise,
          actorUserId,
        );
        await transaction.auditEvent.create({
          data: {
            organizationId: context.organizationId,
            propertyId: sourcePropertyId,
            actorUserId,
            action: "allocation.transferred",
            entityType: "Allocation",
            entityId: allocationId,
            reason: input.reason,
            metadata: {
              newAllocationId: allocation.id,
              fromPropertyId: sourcePropertyId,
              toPropertyId: destinationPropertyId,
              fromBedId: currentInTransaction.bedId,
              toBedId: input.bedId,
            },
          },
        });
        return Object.assign(allocation, {
          isFirstAllocation: false,
          rentInvoiceId,
        });
      });
      await this.enqueueAllocationNotifications(
        allocation,
        context.organizationId,
        destinationPropertyId,
      );
      return allocation;
    } catch (error) {
      this.mapAllocationConflict(error);
    }
  }

  async moveOut(input: MoveOutDto, actorUserId: string) {
    const context = this.requireTenant();
    const now = new Date();
    const active = await this.prisma.allocation.findFirst({
      where: {
        organizationId: context.organizationId,
        tenantId: input.tenantId,
        status: AllocationStatus.ACTIVE,
        startedAt: { lte: now },
        OR: [{ endedAt: null }, { endedAt: { gt: now } }],
      },
      include: {
        tenant: { select: { id: true, userId: true, propertyId: true } },
        bed: {
          select: {
            room: {
              select: {
                floor: {
                  select: {
                    building: {
                      select: { property: { select: { id: true } } },
                    },
                  },
                },
              },
            },
          },
        },
      },
    });
    if (!active) throw this.notFound();
    const propertyId = this.propertyIdOf(active.bed);
    if (active.tenant.propertyId !== propertyId) throw this.notFound();
    await this.assertPropertyPermission(
      actorUserId,
      context,
      "allocation.move_out_settle",
      propertyId,
    );

    try {
      return await this.prisma.$transaction(async (transaction) => {
        const current = await transaction.allocation.findFirst({
          where: {
            id: active.id,
            organizationId: context.organizationId,
            tenantId: input.tenantId,
            status: AllocationStatus.ACTIVE,
            startedAt: { lte: now },
            OR: [{ endedAt: null }, { endedAt: { gt: now } }],
          },
          select: {
            id: true,
            organizationId: true,
            tenantId: true,
            bedId: true,
            startedAt: true,
            endedAt: true,
            rentAmountPaise: true,
            depositAmountPaise: true,
            tenant: {
              select: {
                userId: true,
                propertyId: true,
                isActive: true,
              },
            },
          },
        });
        if (
          !current ||
          !current.tenant.isActive ||
          current.tenant.propertyId !== propertyId
        ) {
          throw this.notFound();
        }

        const prepaidRentCreditPaise =
          await this.billing.finalizeAllocationRent(transaction, current, now);
        const ended = await transaction.allocation.updateMany({
          where: {
            id: current.id,
            organizationId: context.organizationId,
            status: AllocationStatus.ACTIVE,
            startedAt: { lte: now },
            OR: [{ endedAt: null }, { endedAt: { gt: now } }],
          },
          data: {
            status: AllocationStatus.SETTLEMENT_PENDING,
            endedAt: now,
            reason: input.reason,
          },
        });
        if (ended.count !== 1) throw this.allocationConflict();

        const tenantUpdate = await transaction.tenant.updateMany({
          where: {
            id: input.tenantId,
            organizationId: context.organizationId,
            isActive: true,
          },
          data: { isActive: false },
        });
        if (tenantUpdate.count !== 1) throw this.notFound();
        if (current.tenant.userId) {
          await transaction.userMembership.updateMany({
            where: {
              organizationId: context.organizationId,
              userId: current.tenant.userId,
              isActive: true,
              role: { is: { key: "resident" } },
            },
            data: { isActive: false },
          });
        }
        const settlement = await this.billing.createDepositSettlementDraft(
          transaction,
          current,
          actorUserId,
          input.reason,
          prepaidRentCreditPaise,
        );
        await transaction.auditEvent.create({
          data: {
            organizationId: context.organizationId,
            propertyId,
            actorUserId,
            action: "allocation.move_out",
            entityType: "Allocation",
            entityId: current.id,
            reason: input.reason,
            metadata: {
              tenantId: input.tenantId,
              bedId: current.bedId,
              propertyId,
            },
          },
        });
        return {
          tenantId: input.tenantId,
          allocationId: current.id,
          movedOutAt: now,
          settlementId: settlement.id,
        };
      });
    } catch (error) {
      this.mapAllocationConflict(error);
    }
  }

  private async findActiveBed(
    client: PrismaService | Prisma.TransactionClient,
    bedId: string,
    organizationId: string,
  ): Promise<BedProperty | null> {
    return client.bed.findFirst({
      where: {
        id: bedId,
        organizationId,
        isActive: true,
        room: {
          isActive: true,
          floor: {
            isActive: true,
            building: {
              isActive: true,
              property: { isActive: true, organizationId },
            },
          },
        },
      },
      select: {
        id: true,
        monthlyRentPaise: true,
        depositAmountPaise: true,
        room: {
          select: {
            floor: {
              select: {
                building: {
                  select: { property: { select: { id: true } } },
                },
              },
            },
          },
        },
      },
    });
  }

  private async findActiveAllocation(
    client: PrismaService | Prisma.TransactionClient,
    allocationId: string,
    organizationId: string,
    now: Date,
  ) {
    return client.allocation.findFirst({
      where: {
        id: allocationId,
        organizationId,
        status: AllocationStatus.ACTIVE,
        startedAt: { lte: now },
        OR: [{ endedAt: null }, { endedAt: { gt: now } }],
      },
      include: {
        tenant: {
          select: {
            id: true,
            userId: true,
            propertyId: true,
            isActive: true,
          },
        },
        bed: {
          select: {
            id: true,
            room: {
              select: {
                floor: {
                  select: {
                    building: {
                      select: { property: { select: { id: true } } },
                    },
                  },
                },
              },
            },
          },
        },
      },
    });
  }

  private async requireActiveTenant(
    client: PrismaService | Prisma.TransactionClient,
    tenantId: string,
    organizationId: string,
    propertyId: string,
  ): Promise<void> {
    const tenant = await client.tenant.findFirst({
      where: {
        id: tenantId,
        organizationId,
        propertyId,
        isActive: true,
      },
      select: { id: true },
    });
    if (!tenant) throw this.notFound();
  }

  private async moveResidentPropertyAssignment(
    transaction: Prisma.TransactionClient,
    userId: string | null,
    organizationId: string,
    propertyId: string,
  ): Promise<void> {
    if (!userId) return;
    const membership = await transaction.userMembership.findFirst({
      where: {
        organizationId,
        userId,
        isActive: true,
        role: { is: { key: "resident" } },
      },
      select: { id: true },
    });
    if (!membership) return;
    await transaction.propertyAssignment.deleteMany({
      where: { organizationId, membershipId: membership.id },
    });
    await transaction.propertyAssignment.create({
      data: {
        organizationId,
        propertyId,
        membershipId: membership.id,
        userId,
      },
    });
  }

  private propertyIdOf(bed: {
    room: { floor: { building: { property: { id: string } } } };
  }): string {
    return bed.room.floor.building.property.id;
  }

  private async assertPropertyPermission(
    userId: string,
    context: TenantContextValue,
    permission:
      | "allocation.create"
      | "allocation.manage"
      | "allocation.transfer"
      | "allocation.move_out_settle"
      | "invoice.manage",
    propertyId: string,
  ): Promise<void> {
    if (
      !(await this.policy.can(userId, permission, {
        propertyId,
        tenantContext: context,
      }))
    ) {
      throw this.notFound();
    }
  }

  private requireTenant(): TenantContextValue {
    const context = this.tenantContext.current();
    if (!context) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.FORBIDDEN,
        "Tenant context is required",
      );
    }
    return context;
  }

  private mapAllocationConflict(error: unknown): never {
    const knownError =
      error instanceof Prisma.PrismaClientKnownRequestError ? error : undefined;
    const databaseError =
      typeof knownError?.meta?.database_error === "string"
        ? knownError.meta.database_error
        : "";
    const errorText = error instanceof Error ? error.message : "";
    if (
      (knownError?.code === "P2004" &&
        /23P01|Allocation_active_bed_no_overlap/i.test(databaseError)) ||
      knownError?.code === "P2034" ||
      /23P01|Allocation_active_bed_no_overlap/i.test(errorText)
    ) {
      throw this.allocationConflict();
    }
    throw error;
  }

  private allocationConflict(): AppException {
    return new AppException(
      HttpStatus.CONFLICT,
      AppErrorCode.ALLOCATION_CONFLICT,
      "The tenant or bed already has an overlapping active allocation",
    );
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      "Resource not found",
    );
  }
}
