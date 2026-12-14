import { HttpStatus, Injectable, Optional } from "@nestjs/common";
import { randomUUID } from "node:crypto";
import {
  AllocationStatus,
  DepositSettlementStatus,
  InvoiceKind,
  InvoiceStatus,
  LedgerDirection,
  LedgerEntryType,
  NotificationChannel,
  NotificationType,
  PaymentAttemptStatus,
  PaymentOrderStatus,
  PaymentStatus,
  Prisma,
  RefundMethod,
  RefundStatus,
  SettlementDeductionType,
} from "../prisma/generated-prisma";
import { AppErrorCode } from "../common/app-error-codes";
import { AppException } from "../common/app-exception";
import { paginate } from "../common/pagination";
import { PolicyService } from "../authorization/policy.service";
import { PrismaService } from "../prisma/prisma.service";
import {
  TenantContextService,
  TenantContextValue,
} from "../tenant/tenant-context.service";
import {
  AddSettlementDeductionsDto,
  BillingSettingsDto,
  CreatePaymentOrderDto,
  CreateRefundDto,
  RecordManualPaymentDto,
} from "./dto/billing.dto";
import { BillingListQueryDto } from "./dto/billing-list.dto";
import { RazorpayAdapter } from "./razorpay.adapter";
import { proratedRent, rentPeriodEnd, rentPeriodStart } from "./rent-period";
import { NotificationsService } from "../communications/notifications.service";
import { notificationKey } from "../communications/domain/idempotency";

type DbTransaction = Prisma.TransactionClient;
type AllocationBillingSnapshot = {
  id: string;
  organizationId: string;
  tenantId: string;
  startedAt: Date;
  endedAt: Date | null;
  rentAmountPaise: bigint;
  depositAmountPaise: bigint;
  bedId: string;
};

interface RazorpayWebhookBody {
  event?: unknown;
  payload?: {
    payment?: { entity?: Record<string, unknown> };
    refund?: { entity?: Record<string, unknown> };
  };
}

function invoicePropertyScope(propertyIds: string[]): Prisma.InvoiceWhereInput {
  return {
    allocation: {
      is: {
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
      },
    },
  };
}

@Injectable()
export class BillingService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
    private readonly policy: PolicyService,
    private readonly razorpay: RazorpayAdapter,
    @Optional() private readonly notifications?: NotificationsService,
  ) {}

  async createAllocationInvoices(
    transaction: DbTransaction,
    allocation: AllocationBillingSnapshot,
    depositInvoicePaise: bigint = allocation.depositAmountPaise,
    rentCreditPaise = 0n,
    actorUserId?: string,
  ): Promise<string> {
    const firstPeriodStart = this.utcDay(allocation.startedAt);
    await this.createInvoice(transaction, {
      organizationId: allocation.organizationId,
      tenantId: allocation.tenantId,
      allocationId: allocation.id,
      kind: InvoiceKind.DEPOSIT,
      description: "Security deposit",
      amountPaise: depositInvoicePaise,
      dueAt: allocation.startedAt,
    });

    const rentInvoice = await this.createRentInvoice(
      transaction,
      allocation,
      firstPeriodStart,
      rentPeriodEnd(firstPeriodStart, firstPeriodStart.getUTCDate()),
      allocation.rentAmountPaise,
      true,
    );
    if (rentCreditPaise > 0n) {
      await this.applyRentCredit(
        transaction,
        allocation.organizationId,
        allocation.tenantId,
        rentInvoice.id,
        rentCreditPaise,
        actorUserId,
      );
    }
    return rentInvoice.id;
  }

  async finalizeAllocationRent(
    transaction: DbTransaction,
    allocation: AllocationBillingSnapshot,
    endedAt: Date,
  ): Promise<bigint> {
    const start = this.utcDay(allocation.startedAt);
    const end = this.utcDay(endedAt);
    const anchorDay = start.getUTCDate();
    const periodStart = rentPeriodStart(start, end, anchorDay);
    const periodEnd = rentPeriodEnd(periodStart, anchorDay);
    const amount =
      end > periodStart
        ? proratedRent(allocation.rentAmountPaise, periodStart, end, periodEnd)
        : 0n;

    const affectedLines = await transaction.invoiceLine.findMany({
      where: {
        organizationId: allocation.organizationId,
        allocationId: allocation.id,
        invoice: {
          kind: InvoiceKind.RENT,
          status: { not: InvoiceStatus.CANCELLED },
        },
        OR: [
          { periodStart: { gte: end } },
          {
            AND: [{ periodStart: { lt: end } }, { periodEnd: { gt: end } }],
          },
        ],
      },
      include: { invoice: true },
    });
    let prepaidRentCreditPaise = 0n;
    const cancelledInvoices = new Set<string>();
    for (const line of affectedLines) {
      if (cancelledInvoices.has(line.invoiceId)) continue;
      await this.lockInvoice(
        transaction,
        allocation.organizationId,
        line.invoiceId,
      );
      const currentInvoice = await transaction.invoice.findFirst({
        where: {
          id: line.invoiceId,
          organizationId: allocation.organizationId,
        },
        select: { status: true },
      });
      if (
        !currentInvoice ||
        currentInvoice.status === InvoiceStatus.CANCELLED
      ) {
        continue;
      }
      const alreadyPaid = await this.invoiceNetPaid(
        transaction,
        allocation.organizationId,
        line.invoiceId,
      );
      if (alreadyPaid > 0n) prepaidRentCreditPaise += alreadyPaid;
      await this.cancelOpenOrdersForInvoice(
        transaction,
        allocation.organizationId,
        line.invoiceId,
      );
      await transaction.invoice.update({
        where: { id: line.invoiceId },
        data: {
          status: InvoiceStatus.CANCELLED,
          voidReason: "Rent period shortened by allocation end",
        },
      });
      cancelledInvoices.add(line.invoiceId);
    }

    if (amount > 0n && periodStart < end && periodEnd > end) {
      const partialLine = await transaction.invoiceLine.findFirst({
        where: {
          organizationId: allocation.organizationId,
          allocationId: allocation.id,
          periodStart,
          periodEnd: end,
        },
        select: { id: true },
      });
      if (!partialLine) {
        await this.createRentInvoice(
          transaction,
          allocation,
          periodStart,
          end,
          amount,
        );
      }
    }
    return prepaidRentCreditPaise;
  }

  async runRentCatchup(now = new Date()): Promise<number> {
    const organizations = await this.prisma.organization.findMany({
      where: { isActive: true },
      select: { id: true, name: true, rentInvoiceLeadDays: true },
    });
    let createdCount = 0;
    for (const organization of organizations) {
      const leadCutoff = new Date(
        this.utcDay(now).getTime() +
          organization.rentInvoiceLeadDays * 24 * 60 * 60 * 1000,
      );
      const allocations = await this.prisma.allocation.findMany({
        where: {
          organizationId: organization.id,
          status: AllocationStatus.ACTIVE,
          startedAt: { lte: leadCutoff },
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
            select: { email: true, firstName: true, lastName: true },
          },
          bed: {
            select: {
              room: {
                select: {
                  floor: {
                    select: {
                      building: {
                        select: {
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

      for (const allocation of allocations) {
        let periodStart = this.utcDay(allocation.startedAt);
        const anchorDay = periodStart.getUTCDate();
        for (let count = 0; count < 240; count += 1) {
          const periodEnd = rentPeriodEnd(periodStart, anchorDay);
          if (periodStart > leadCutoff) break;
          if (
            allocation.endedAt &&
            periodStart >= this.utcDay(allocation.endedAt)
          )
            break;
          const effectiveEnd =
            allocation.endedAt && allocation.endedAt < periodEnd
              ? this.utcDay(allocation.endedAt)
              : periodEnd;
          const amount =
            effectiveEnd < periodEnd
              ? proratedRent(
                  allocation.rentAmountPaise,
                  periodStart,
                  effectiveEnd,
                  periodEnd,
                )
              : allocation.rentAmountPaise;
          if (effectiveEnd > periodStart && amount > 0n) {
            const createInvoice = async () =>
              this.prisma.$transaction(async (transaction) => {
                const exists = await transaction.invoiceLine.findFirst({
                  where: {
                    organizationId: allocation.organizationId,
                    allocationId: allocation.id,
                    periodStart,
                    periodEnd: effectiveEnd,
                  },
                  select: { id: true },
                });
                if (exists) return null;
                const invoice = await this.createRentInvoice(
                  transaction,
                  allocation,
                  periodStart,
                  effectiveEnd,
                  amount,
                );
                return invoice.id;
              });
            let createdInvoiceId: string | null = null;
            try {
              createdInvoiceId = await createInvoice();
            } catch (error) {
              if (!this.isUniqueViolation(error)) throw error;
            }
            if (createdInvoiceId) {
              createdCount += 1;
              await this.enqueueRentInvoice(
                organization,
                allocation,
                createdInvoiceId,
              );
            }
          }
          periodStart = periodEnd;
        }
      }
      const outstandingInvoices = await this.prisma.invoice.findMany({
        where: {
          organizationId: organization.id,
          status: {
            in: [
              InvoiceStatus.ISSUED,
              InvoiceStatus.PARTIALLY_PAID,
              InvoiceStatus.OVERDUE,
            ],
          },
        },
      });
      for (const invoice of outstandingInvoices) {
        await this.prisma.$transaction((transaction) =>
          this.refreshInvoiceStatus(transaction, invoice, now),
        );
      }
      const draftInvoicePageSize = 100;
      let draftInvoiceSkip = 0;
      while (true) {
        const draftRentInvoices = await this.prisma.invoice.findMany({
          where: {
            organizationId: organization.id,
            kind: InvoiceKind.RENT,
            status: InvoiceStatus.DRAFT,
          },
          include: {
            tenant: {
              select: { email: true, firstName: true, lastName: true },
            },
            allocation: {
              select: {
                id: true,
                bed: {
                  select: {
                    room: {
                      select: {
                        floor: {
                          select: {
                            building: {
                              select: {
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
            },
          },
          orderBy: { id: "asc" },
          skip: draftInvoiceSkip,
          take: draftInvoicePageSize,
        });
        if (draftRentInvoices.length === 0) break;
        for (const invoice of draftRentInvoices) {
          if (!invoice.dueAt) continue;
          const issueAt = new Date(
            invoice.dueAt.getTime() -
              organization.rentInvoiceLeadDays * 24 * 60 * 60 * 1000,
          );
          if (issueAt > now) continue;
          const issued = await this.prisma.$transaction(async (transaction) => {
            const current = await transaction.invoice.findFirst({
              where: {
                id: invoice.id,
                organizationId: organization.id,
                status: InvoiceStatus.DRAFT,
                kind: InvoiceKind.RENT,
              },
              select: { id: true },
            });
            if (!current) return null;
            await transaction.invoice.update({
              where: { id: invoice.id },
              data: { status: InvoiceStatus.ISSUED, issuedAt: now },
            });
            return invoice.id;
          });
          if (issued) {
            await this.enqueueRentInvoice(
              organization,
              {
                id: invoice.allocation?.id ?? "",
                tenantId: invoice.tenantId ?? "",
                tenant: invoice.tenant ?? undefined,
                bed: invoice.allocation?.bed,
              },
              issued,
            );
          }
        }
        draftInvoiceSkip += draftRentInvoices.length;
      }
    }
    return createdCount;
  }

  async createPaymentOrder(input: CreatePaymentOrderDto, actorUserId: string) {
    const context = this.requireTenant();
    const invoice = await this.findInvoiceForActor(
      input.invoiceId,
      actorUserId,
      context,
    );
    if (!invoice) throw this.notFound();

    const created = await this.prisma.$transaction(async (transaction) => {
      await this.lockInvoice(transaction, context.organizationId, invoice.id);
      const current = await transaction.invoice.findFirst({
        where: { id: invoice.id, organizationId: context.organizationId },
        include: { tenant: { select: { userId: true } } },
      });
      if (!current) throw this.notFound();
      await this.assertCanPayInvoice(
        actorUserId,
        context,
        current,
        invoice.propertyId,
      );
      if (
        current.status !== InvoiceStatus.ISSUED &&
        current.status !== InvoiceStatus.PARTIALLY_PAID &&
        current.status !== InvoiceStatus.OVERDUE
      ) {
        throw this.invoiceNotPayable();
      }

      const existingKey = await transaction.paymentOrder.findFirst({
        where: {
          organizationId: context.organizationId,
          idempotencyKey: input.idempotencyKey,
        },
      });
      if (existingKey) {
        const requestedAmount =
          input.amountPaise === undefined
            ? existingKey.amountPaise
            : BigInt(input.amountPaise);
        if (
          existingKey.invoiceId !== current.id ||
          existingKey.amountPaise !== requestedAmount
        ) {
          throw this.paymentOrderConflict();
        }
        if (
          existingKey.status === PaymentOrderStatus.OPEN &&
          existingKey.expiresAt > new Date() &&
          existingKey.razorpayOrderId
        ) {
          return existingKey;
        }
        throw this.paymentOrderConflict();
      }

      const settings = await transaction.organization.findFirst({
        where: { id: context.organizationId },
        select: {
          allowPartialPayments: true,
          minPartialAmountPaise: true,
          maxPartialPaymentsPerInvoice: true,
        },
      });
      if (!settings) throw this.notFound();
      const openOrders = await transaction.paymentOrder.findMany({
        where: {
          organizationId: context.organizationId,
          invoiceId: current.id,
          status: {
            in: [
              PaymentOrderStatus.CREATING,
              PaymentOrderStatus.OPEN,
              PaymentOrderStatus.RECONCILIATION_REQUIRED,
            ],
          },
        },
      });
      for (const openOrder of openOrders) {
        if (
          openOrder.expiresAt <= new Date() &&
          openOrder.status === PaymentOrderStatus.OPEN
        ) {
          await transaction.paymentOrder.update({
            where: { id: openOrder.id },
            data: { status: PaymentOrderStatus.EXPIRED },
          });
        } else if (
          openOrder.expiresAt <= new Date() &&
          openOrder.status === PaymentOrderStatus.CREATING
        ) {
          await transaction.paymentOrder.update({
            where: { id: openOrder.id },
            data: { status: PaymentOrderStatus.FAILED },
          });
        } else {
          throw this.paymentOrderConflict();
        }
      }

      const balance = await this.invoiceBalance(transaction, current);
      const openAmount = openOrders
        .filter((order) => order.expiresAt > new Date())
        .reduce((sum, order) => sum + order.amountPaise, 0n);
      const available = balance - openAmount;
      if (available <= 0n) throw this.invoiceNotPayable();
      const amount =
        input.amountPaise === undefined ? available : BigInt(input.amountPaise);
      if (amount <= 0n || amount > available) throw this.invoiceNotPayable();
      const partial = amount < available;
      if (partial && !settings.allowPartialPayments) {
        throw new AppException(
          HttpStatus.BAD_REQUEST,
          AppErrorCode.PARTIAL_PAYMENT_NOT_ALLOWED,
          "Partial payments are not enabled for this organization",
        );
      }
      if (partial && amount < settings.minPartialAmountPaise) {
        throw new AppException(
          HttpStatus.BAD_REQUEST,
          AppErrorCode.PARTIAL_PAYMENT_NOT_ALLOWED,
          "Payment is below the configured partial-payment minimum",
        );
      }
      const settledPayments = await transaction.payment.count({
        where: {
          organizationId: context.organizationId,
          invoiceId: current.id,
          status: PaymentStatus.PAID,
        },
      });
      if (
        partial &&
        settings.maxPartialPaymentsPerInvoice !== null &&
        settledPayments >= settings.maxPartialPaymentsPerInvoice
      ) {
        throw new AppException(
          HttpStatus.BAD_REQUEST,
          AppErrorCode.PARTIAL_PAYMENT_NOT_ALLOWED,
          "The configured payment-installment limit has been reached",
        );
      }

      return transaction.paymentOrder.create({
        data: {
          organizationId: context.organizationId,
          invoiceId: current.id,
          amountPaise: amount,
          idempotencyKey: input.idempotencyKey,
          status: PaymentOrderStatus.CREATING,
          expiresAt: new Date(Date.now() + 30 * 60 * 1000),
          createdByUserId: actorUserId,
        },
      });
    });

    if (created.status === PaymentOrderStatus.OPEN && created.razorpayOrderId) {
      return this.paymentOrderResponse(created);
    }

    try {
      const providerOrder = await this.razorpay.createOrder(
        created.amountPaise,
        created.id,
      );
      if (
        providerOrder.amount !== Number(created.amountPaise) ||
        providerOrder.currency !== "INR" ||
        typeof providerOrder.id !== "string"
      ) {
        await this.prisma.paymentOrder.update({
          where: { id: created.id },
          data: { status: PaymentOrderStatus.RECONCILIATION_REQUIRED },
        });
        throw this.paymentReconciliationRequired();
      }
      const order = await this.prisma.paymentOrder.update({
        where: { id: created.id },
        data: {
          status: PaymentOrderStatus.OPEN,
          razorpayOrderId: providerOrder.id,
        },
      });
      return this.paymentOrderResponse(order);
    } catch (error) {
      const response =
        error instanceof AppException ? error.getResponse() : undefined;
      if (
        typeof response === "object" &&
        response !== null &&
        "code" in response &&
        response.code === AppErrorCode.PAYMENT_RECONCILIATION_REQUIRED
      ) {
        throw error;
      }
      await this.prisma.paymentOrder.update({
        where: { id: created.id },
        data: { status: PaymentOrderStatus.FAILED },
      });
      throw error;
    }
  }

  async recordManualPayment(
    input: RecordManualPaymentDto,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    const invoice = await this.findInvoiceForActor(
      input.invoiceId,
      actorUserId,
      context,
    );
    if (!invoice) throw this.notFound();
    const payment = await this.prisma.$transaction(async (transaction) => {
      await this.lockInvoice(
        transaction,
        context.organizationId,
        input.invoiceId,
      );
      const current = await transaction.invoice.findFirst({
        where: { id: input.invoiceId, organizationId: context.organizationId },
      });
      if (!current) throw this.notFound();
      await this.assertStaffPermission(
        actorUserId,
        context,
        "payment.record",
        invoice.propertyId,
      );
      const balance = await this.invoiceBalance(transaction, current);
      const activeOrders = await transaction.paymentOrder.findMany({
        where: {
          organizationId: context.organizationId,
          invoiceId: current.id,
          status: {
            in: [
              PaymentOrderStatus.CREATING,
              PaymentOrderStatus.OPEN,
              PaymentOrderStatus.RECONCILIATION_REQUIRED,
            ],
          },
        },
      });
      for (const order of activeOrders) {
        if (
          order.expiresAt > new Date() ||
          order.status === PaymentOrderStatus.RECONCILIATION_REQUIRED
        ) {
          throw this.paymentOrderConflict();
        }
        await transaction.paymentOrder.update({
          where: { id: order.id },
          data: {
            status:
              order.status === PaymentOrderStatus.OPEN
                ? PaymentOrderStatus.EXPIRED
                : PaymentOrderStatus.FAILED,
          },
        });
      }
      const organization = await transaction.organization.findFirst({
        where: { id: context.organizationId },
        select: {
          allowPartialPayments: true,
          minPartialAmountPaise: true,
          maxPartialPaymentsPerInvoice: true,
        },
      });
      if (!organization) throw this.notFound();
      const amountPaise = balance;
      if (
        amountPaise <= 0n ||
        (current.status !== InvoiceStatus.ISSUED &&
          current.status !== InvoiceStatus.PARTIALLY_PAID &&
          current.status !== InvoiceStatus.OVERDUE)
      ) {
        throw this.invoiceNotPayable();
      }
      const existingReference = await transaction.payment.findFirst({
        where: {
          organizationId: context.organizationId,
          provider: input.method.toLowerCase(),
          providerRef: input.referenceNumber,
        },
        select: { id: true },
      });
      if (existingReference) throw this.paymentOrderConflict();
      const saved = await transaction.payment.create({
        data: {
          organizationId: context.organizationId,
          invoiceId: current.id,
          amountPaise,
          provider: input.method.toLowerCase(),
          providerRef: input.referenceNumber,
          status: PaymentStatus.PAID,
          paidAt: new Date(),
        },
      });
      const entry = await transaction.ledgerEntry.create({
        data: {
          organizationId: context.organizationId,
          invoiceId: current.id,
          paymentId: saved.id,
          type: LedgerEntryType.PAYMENT,
          direction: LedgerDirection.IN,
          amountPaise,
          reason: input.reason,
          createdByUserId: actorUserId,
        },
      });
      await this.issueReceipt(
        transaction,
        context.organizationId,
        entry.id,
        "PAYMENT",
      );
      await this.refreshInvoiceStatus(transaction, current);
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId: invoice.propertyId,
          actorUserId,
          action: "payment.recorded",
          entityType: "Payment",
          entityId: saved.id,
          reason: input.reason,
          metadata: {
            invoiceId: current.id,
            amountPaise: amountPaise.toString(),
            method: input.method,
          },
        },
      });
      return saved;
    });
    return payment;
  }

  async processWebhook(
    rawBody: Buffer | undefined,
    eventId: string | undefined,
    signature: string | undefined,
  ): Promise<{ received: true; duplicate?: true }> {
    if (
      !rawBody ||
      !eventId ||
      eventId.length > 200 ||
      !this.razorpay.verifyWebhookSignature(rawBody, signature)
    ) {
      throw new AppException(
        HttpStatus.UNAUTHORIZED,
        AppErrorCode.PAYMENT_WEBHOOK_SIGNATURE_INVALID,
        "Payment webhook signature is invalid",
      );
    }

    let payload: RazorpayWebhookBody;
    try {
      payload = JSON.parse(rawBody.toString("utf8")) as RazorpayWebhookBody;
    } catch {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.VALIDATION_FAILED,
        "Payment webhook payload is invalid",
      );
    }
    if (typeof payload.event !== "string") {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.VALIDATION_FAILED,
        "Payment webhook event is missing",
      );
    }

    const eventType = payload.event;
    const paymentEntity = payload.payload?.payment?.entity;
    const refundEntity = payload.payload?.refund?.entity;
    const orderId = this.stringValue(paymentEntity?.order_id);
    const razorpayPaymentId =
      this.stringValue(paymentEntity?.id) ??
      this.stringValue(refundEntity?.payment_id);
    const refundProviderId = this.stringValue(refundEntity?.id);

    const order = orderId
      ? await this.prisma.paymentOrder.findFirst({
          where: { razorpayOrderId: orderId },
        })
      : null;
    let refund = refundProviderId
      ? await this.prisma.refund.findFirst({
          where: {
            providerRef: refundProviderId,
            method: RefundMethod.RAZORPAY,
          },
          include: { payment: true },
        })
      : null;
    if (!refund && refundEntity) {
      const providerPaymentId = this.stringValue(refundEntity.payment_id);
      const amount = this.integerValue(refundEntity.amount);
      if (providerPaymentId && amount && amount > 0) {
        const payments = await this.prisma.payment.findMany({
          where: {
            providerRef: providerPaymentId,
            provider: "razorpay",
          },
          select: { id: true },
          take: 2,
        });
        if (payments.length === 1) {
          const candidates = await this.prisma.refund.findMany({
            where: {
              paymentId: payments[0].id,
              method: RefundMethod.RAZORPAY,
              status: RefundStatus.PENDING,
              providerRef: null,
              amountPaise: BigInt(amount),
            },
            include: { payment: true },
            take: 2,
          });
          if (candidates.length === 1) refund = candidates[0];
        }
      }
    }
    const organizationId =
      order?.organizationId ?? refund?.organizationId ?? null;

    try {
      await this.prisma.$transaction(async (transaction) => {
        const event = await transaction.providerEvent.create({
          data: {
            organizationId,
            eventId,
            eventType,
            razorpayPaymentId,
            rawPayload: this.sanitizeWebhookPayload(payload),
            signatureVerified: true,
          },
        });
        if (order && paymentEntity) {
          await this.processPaymentEvent(
            transaction,
            event.id,
            order.id,
            eventType,
            paymentEntity,
          );
        } else if (refund && refundEntity) {
          await this.processRefundEvent(
            transaction,
            event.id,
            refund,
            eventType,
            refundEntity,
          );
        }
      });
    } catch (error) {
      if (this.isUniqueViolation(error)) {
        const duplicate = await this.prisma.providerEvent.findFirst({
          where: { eventId },
          select: { id: true },
        });
        if (duplicate) return { received: true, duplicate: true };
      }
      throw error;
    }
    return { received: true };
  }

  async requestRefund(input: CreateRefundDto, actorUserId: string) {
    const context = this.requireTenant();
    const payment = await this.prisma.payment.findFirst({
      where: { id: input.paymentId, organizationId: context.organizationId },
      include: {
        invoice: {
          include: {
            allocation: {
              include: {
                bed: {
                  include: {
                    room: {
                      include: {
                        floor: {
                          include: {
                            building: { select: { propertyId: true } },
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
      },
    });
    if (!payment || !payment.invoice) throw this.notFound();
    const method = input.method ?? RefundMethod.RAZORPAY;
    const propertyId = this.propertyIdOf(payment.invoice.allocation);
    await this.assertStaffPermission(
      actorUserId,
      context,
      "payment.refund",
      propertyId,
    );
    if (method === RefundMethod.RAZORPAY && !payment.providerRef) {
      throw this.paymentReconciliationRequired();
    }
    if (method !== RefundMethod.RAZORPAY && !input.referenceNumber) {
      throw this.invalidInput(
        "Cash and bank refunds require a reference number",
      );
    }
    if (method === RefundMethod.RAZORPAY && payment.provider !== "razorpay") {
      throw this.invalidInput(
        "Only Razorpay payments can be refunded through Razorpay",
      );
    }
    const result = await this.prisma.$transaction(async (transaction) => {
      await transaction.$queryRaw`
        SELECT "id" FROM "Payment"
        WHERE "id" = ${payment.id}
          AND "organizationId" = ${context.organizationId}
        FOR UPDATE
      `;
      const existing = await transaction.refund.findFirst({
        where: {
          organizationId: context.organizationId,
          idempotencyKey: input.idempotencyKey,
        },
      });
      if (existing) {
        if (existing.paymentId !== payment.id || existing.method !== method) {
          throw this.paymentOrderConflict();
        }
        return { refund: existing, isNew: false };
      }
      const paidRefunds = await transaction.ledgerEntry.findMany({
        where: {
          organizationId: context.organizationId,
          paymentId: payment.id,
          type: LedgerEntryType.REFUND,
          direction: LedgerDirection.OUT,
        },
        select: { amountPaise: true },
      });
      const pendingRefunds = await transaction.refund.findMany({
        where: {
          organizationId: context.organizationId,
          paymentId: payment.id,
          status: RefundStatus.PENDING,
        },
        select: { amountPaise: true },
      });
      const alreadyRefunded = [...paidRefunds, ...pendingRefunds].reduce(
        (sum, item) => sum + item.amountPaise,
        0n,
      );
      const amountPaise = payment.amountPaise - alreadyRefunded;
      if (amountPaise <= 0n) {
        throw new AppException(
          HttpStatus.CONFLICT,
          AppErrorCode.PAYMENT_REFUND_LIMIT_EXCEEDED,
          "Refund amount exceeds the refundable payment balance",
        );
      }
      const refund = await transaction.refund.create({
        data: {
          organizationId: context.organizationId,
          paymentId: payment.id,
          amountPaise,
          reason: input.reason,
          method,
          referenceNumber: input.referenceNumber,
          status: RefundStatus.PENDING,
          requestedByUserId: actorUserId,
          idempotencyKey: input.idempotencyKey,
        },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          actorUserId,
          action: "payment.refund.requested",
          entityType: "Refund",
          entityId: refund.id,
          reason: input.reason,
          metadata: {
            paymentId: payment.id,
            amountPaise: amountPaise.toString(),
            method,
          },
        },
      });
      return { refund, isNew: true };
    });

    if (
      result.isNew &&
      result.refund.method === RefundMethod.RAZORPAY &&
      !result.refund.providerRef
    ) {
      const providerRefund = await this.razorpay.createRefund(
        payment.providerRef!,
        result.refund.amountPaise,
        result.refund.id,
      );
      if (
        providerRefund.payment_id !== payment.providerRef ||
        providerRefund.amount !== Number(result.refund.amountPaise) ||
        providerRefund.currency !== payment.currency
      ) {
        await this.prisma.auditEvent.create({
          data: {
            organizationId: context.organizationId,
            propertyId,
            actorUserId,
            action: "payment.refund.reconciliation_required",
            entityType: "Refund",
            entityId: result.refund.id,
            reason: input.reason,
            metadata: { paymentId: payment.id },
          },
        });
        throw this.paymentReconciliationRequired();
      }
      return this.prisma.refund.update({
        where: { id: result.refund.id },
        data: { providerRef: providerRefund.id },
      });
    }
    return result.refund;
  }

  async completeManualRefund(
    refundId: string,
    referenceNumber: string,
    reason: string,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    if (!referenceNumber.trim() || !reason.trim()) {
      throw this.invalidInput("A reference number and reason are required");
    }
    return this.prisma.$transaction(async (transaction) => {
      await transaction.$queryRaw`
        SELECT "id" FROM "Refund"
        WHERE "id" = ${refundId}
          AND "organizationId" = ${context.organizationId}
        FOR UPDATE
      `;
      const refund = await transaction.refund.findFirst({
        where: {
          id: refundId,
          organizationId: context.organizationId,
          method: { in: [RefundMethod.CASH, RefundMethod.BANK] },
          status: RefundStatus.PENDING,
        },
        include: { payment: { include: { invoice: true } } },
      });
      if (!refund || !refund.payment.invoice) throw this.notFound();
      if (refund.depositSettlementId) {
        const settlement = await transaction.depositSettlement.findFirst({
          where: {
            id: refund.depositSettlementId,
            organizationId: context.organizationId,
            status: DepositSettlementStatus.APPROVED,
          },
          select: { id: true },
        });
        if (!settlement) throw this.notFound();
      }
      const propertyId = await this.propertyIdForInvoice(
        transaction,
        refund.payment.invoice.id,
        context.organizationId,
      );
      await this.assertStaffPermission(
        actorUserId,
        context,
        "payment.refund",
        propertyId,
      );
      const updated = await transaction.refund.update({
        where: { id: refund.id },
        data: {
          status: RefundStatus.COMPLETED,
          referenceNumber: referenceNumber.trim(),
          processedAt: new Date(),
        },
      });
      const entry = await transaction.ledgerEntry.create({
        data: {
          organizationId: context.organizationId,
          invoiceId: refund.payment.invoice.id,
          paymentId: refund.paymentId,
          refundId: refund.id,
          type: LedgerEntryType.REFUND,
          direction: LedgerDirection.OUT,
          amountPaise: refund.amountPaise,
          reason,
          createdByUserId: actorUserId,
        },
      });
      await this.issueReceipt(
        transaction,
        context.organizationId,
        entry.id,
        "REFUND",
      );
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId,
          actorUserId,
          action: "payment.refund.completed",
          entityType: "Refund",
          entityId: refund.id,
          reason,
          metadata: { referenceNumber: referenceNumber.trim() },
        },
      });
      await this.refreshInvoiceStatus(transaction, refund.payment.invoice);
      await this.completeSettlementIfResolved(
        transaction,
        refund.depositSettlementId,
      );
      return updated;
    });
  }

  async createDepositSettlementDraft(
    transaction: DbTransaction,
    allocation: AllocationBillingSnapshot,
    actorUserId: string,
    reason: string,
    prepaidRentCreditPaise = 0n,
  ) {
    const organization = await transaction.organization.findFirst({
      where: { id: allocation.organizationId },
      select: { depositSettlementDeadlineDays: true },
    });
    if (!organization) throw this.notFound();
    const depositInvoices = await transaction.invoice.findMany({
      where: {
        organizationId: allocation.organizationId,
        tenantId: allocation.tenantId,
        kind: InvoiceKind.DEPOSIT,
      },
      select: { id: true },
    });
    for (const invoice of depositInvoices) {
      await this.lockInvoice(
        transaction,
        allocation.organizationId,
        invoice.id,
      );
      await this.cancelOpenOrdersForInvoice(
        transaction,
        allocation.organizationId,
        invoice.id,
      );
    }
    const depositHeldPaise = await this.netForInvoices(
      transaction,
      allocation.organizationId,
      depositInvoices.map(({ id }) => id),
    );
    const invoiceIds = await transaction.invoice.findMany({
      where: {
        organizationId: allocation.organizationId,
        tenantId: allocation.tenantId,
        status: {
          in: [
            InvoiceStatus.ISSUED,
            InvoiceStatus.PARTIALLY_PAID,
            InvoiceStatus.OVERDUE,
          ],
        },
        kind: { not: InvoiceKind.SETTLEMENT },
      },
      select: { id: true },
    });
    const unpaid = [];
    for (const item of invoiceIds) {
      await this.lockInvoice(transaction, allocation.organizationId, item.id);
      await this.cancelOpenOrdersForInvoice(
        transaction,
        allocation.organizationId,
        item.id,
      );
      const invoice = await transaction.invoice.findFirst({
        where: {
          id: item.id,
          organizationId: allocation.organizationId,
          status: {
            in: [
              InvoiceStatus.ISSUED,
              InvoiceStatus.PARTIALLY_PAID,
              InvoiceStatus.OVERDUE,
            ],
          },
        },
        select: { id: true, totalPaise: true, organizationId: true },
      });
      if (!invoice) continue;
      unpaid.push({
        invoice,
        balance: await this.invoiceBalance(transaction, invoice),
      });
    }
    const deductions = unpaid.filter(({ balance }) => balance > 0n);
    const totalDeductionsPaise = deductions.reduce(
      (sum, { balance }) => sum + balance,
      0n,
    );
    const settlement = await transaction.depositSettlement.create({
      data: {
        organizationId: allocation.organizationId,
        allocationId: allocation.id,
        depositHeldPaise,
        totalDeductionsPaise,
        prepaidRentCreditPaise,
        refundPaise:
          depositHeldPaise + prepaidRentCreditPaise > totalDeductionsPaise
            ? depositHeldPaise + prepaidRentCreditPaise - totalDeductionsPaise
            : 0n,
        shortfallPaise:
          totalDeductionsPaise > depositHeldPaise + prepaidRentCreditPaise
            ? totalDeductionsPaise - depositHeldPaise - prepaidRentCreditPaise
            : 0n,
        reason,
        createdByUserId: actorUserId,
        deadlineAt: new Date(
          Date.now() +
            organization.depositSettlementDeadlineDays * 24 * 60 * 60 * 1000,
        ),
        deductions: {
          create: deductions.map(({ invoice, balance }) => ({
            organizationId: allocation.organizationId,
            invoiceId: invoice.id,
            type: SettlementDeductionType.UNPAID_INVOICE,
            amountPaise: balance,
            reason: "Unpaid invoice balance",
          })),
        },
      },
    });
    return settlement;
  }

  async addSettlementDeductions(
    settlementId: string,
    input: AddSettlementDeductionsDto,
    reason: string,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    return this.prisma.$transaction(async (transaction) => {
      const settlement = await transaction.depositSettlement.findFirst({
        where: {
          id: settlementId,
          organizationId: context.organizationId,
          status: DepositSettlementStatus.DRAFT,
        },
        include: {
          allocation: {
            include: {
              bed: {
                include: {
                  room: {
                    include: {
                      floor: {
                        include: {
                          building: { select: { propertyId: true } },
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
      if (!settlement) throw this.notFound();
      const propertyId =
        settlement.allocation.bed.room.floor.building.propertyId;
      await this.assertStaffPermission(
        actorUserId,
        context,
        "allocation.manage",
        propertyId,
      );
      const newTotal = input.deductions.reduce(
        (sum, item) => sum + BigInt(item.amountPaise),
        settlement.totalDeductionsPaise,
      );
      const refundPaise =
        settlement.depositHeldPaise + settlement.prepaidRentCreditPaise >
        newTotal
          ? settlement.depositHeldPaise +
            settlement.prepaidRentCreditPaise -
            newTotal
          : 0n;
      const shortfallPaise =
        newTotal >
        settlement.depositHeldPaise + settlement.prepaidRentCreditPaise
          ? newTotal -
            settlement.depositHeldPaise -
            settlement.prepaidRentCreditPaise
          : 0n;
      const updated = await transaction.depositSettlement.update({
        where: { id: settlement.id },
        data: {
          totalDeductionsPaise: newTotal,
          refundPaise,
          shortfallPaise,
          deductions: {
            create: input.deductions.map((item) => ({
              organizationId: context.organizationId,
              type: item.type,
              amountPaise: BigInt(item.amountPaise),
              reason: item.reason,
              note: item.note,
            })),
          },
        },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId: settlement.allocation.bed.room.floor.building.propertyId,
          actorUserId,
          action: "deposit_settlement.deductions_added",
          entityType: "DepositSettlement",
          entityId: settlement.id,
          reason,
          metadata: { deductionCount: input.deductions.length },
        },
      });
      return updated;
    });
  }

  async approveSettlement(
    settlementId: string,
    reason: string,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    const prepared = await this.prisma.$transaction(async (transaction) => {
      await transaction.$queryRaw`
        SELECT "id" FROM "DepositSettlement"
        WHERE "id" = ${settlementId}
          AND "organizationId" = ${context.organizationId}
        FOR UPDATE
      `;
      const settlement = await transaction.depositSettlement.findFirst({
        where: {
          id: settlementId,
          organizationId: context.organizationId,
          status: DepositSettlementStatus.DRAFT,
        },
        include: {
          allocation: {
            include: {
              bed: {
                include: {
                  room: { include: { floor: { include: { building: true } } } },
                },
              },
            },
          },
        },
      });
      if (!settlement) {
        throw new AppException(
          HttpStatus.CONFLICT,
          AppErrorCode.SETTLEMENT_NOT_APPROVABLE,
          "Deposit settlement is not in draft status",
        );
      }
      const propertyId =
        settlement.allocation.bed.room.floor.building.propertyId;
      await this.assertStaffPermission(
        actorUserId,
        context,
        "payment.refund",
        propertyId,
      );
      const updated = await transaction.depositSettlement.update({
        where: { id: settlement.id },
        data: {
          status: DepositSettlementStatus.APPROVED,
          approvedByUserId: actorUserId,
          approvedAt: new Date(),
        },
      });

      if (settlement.shortfallPaise > 0n) {
        await this.createInvoice(transaction, {
          organizationId: context.organizationId,
          tenantId: settlement.allocation.tenantId,
          allocationId: settlement.allocationId,
          depositSettlementId: settlement.id,
          kind: InvoiceKind.SETTLEMENT,
          description: "Move-out settlement shortfall",
          amountPaise: settlement.shortfallPaise,
          dueAt: new Date(),
        });
      }

      const refunds = await this.createSettlementRefunds(
        transaction,
        settlement.id,
        settlement.allocation.tenantId,
        settlement.refundPaise,
        actorUserId,
        reason,
      );
      await this.completeSettlementIfResolved(transaction, settlement.id);
      const currentSettlement = await transaction.depositSettlement.findFirst({
        where: { id: settlement.id, organizationId: context.organizationId },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId: settlement.allocation.bed.room.floor.building.propertyId,
          actorUserId,
          action: "deposit_settlement.approved",
          entityType: "DepositSettlement",
          entityId: settlement.id,
          reason,
          metadata: {
            refundPaise: settlement.refundPaise.toString(),
            shortfallPaise: settlement.shortfallPaise.toString(),
          },
        },
      });
      return { settlement: currentSettlement ?? updated, refunds };
    });

    const refunds = [];
    for (const refund of prepared.refunds) {
      if (refund.method !== RefundMethod.RAZORPAY) {
        refunds.push(refund);
        continue;
      }
      try {
        const providerRefund = await this.razorpay.createRefund(
          refund.payment.providerRef!,
          refund.amountPaise,
          refund.id,
        );
        if (
          providerRefund.payment_id !== refund.payment.providerRef ||
          providerRefund.amount !== Number(refund.amountPaise) ||
          providerRefund.currency !== refund.payment.currency
        ) {
          throw this.paymentReconciliationRequired();
        }
        refunds.push(
          await this.prisma.refund.update({
            where: { id: refund.id },
            data: { providerRef: providerRefund.id },
          }),
        );
      } catch (error) {
        await this.prisma.auditEvent.create({
          data: {
            organizationId: refund.organizationId,
            actorUserId,
            action: "payment.refund.reconciliation_required",
            entityType: "Refund",
            entityId: refund.id,
            reason,
            metadata: {
              settlementId,
              paymentId: refund.paymentId,
            },
          },
        });
        throw error;
      }
    }
    return { settlement: prepared.settlement, refunds };
  }

  async cancelSettlement(
    settlementId: string,
    reason: string,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    return this.prisma.$transaction(async (transaction) => {
      const settlement = await transaction.depositSettlement.findFirst({
        where: {
          id: settlementId,
          organizationId: context.organizationId,
          status: {
            in: [
              DepositSettlementStatus.DRAFT,
              DepositSettlementStatus.APPROVED,
            ],
          },
        },
        include: {
          refunds: { select: { id: true } },
          invoice: {
            select: { id: true },
          },
          allocation: {
            include: {
              bed: {
                include: {
                  room: {
                    include: {
                      floor: {
                        include: {
                          building: { select: { propertyId: true } },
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
      if (!settlement) throw this.notFound();
      if (settlement.refunds.length > 0) {
        throw new AppException(
          HttpStatus.CONFLICT,
          AppErrorCode.SETTLEMENT_NOT_APPROVABLE,
          "A settlement with initiated refunds cannot be cancelled",
        );
      }
      if (settlement.invoice) {
        const invoiceEntries = await transaction.ledgerEntry.count({
          where: {
            organizationId: context.organizationId,
            invoiceId: settlement.invoice.id,
          },
        });
        if (invoiceEntries > 0) {
          throw new AppException(
            HttpStatus.CONFLICT,
            AppErrorCode.SETTLEMENT_NOT_APPROVABLE,
            "A settlement with payments cannot be cancelled",
          );
        }
        await transaction.invoice.update({
          where: { id: settlement.invoice.id },
          data: {
            status: InvoiceStatus.CANCELLED,
            voidReason: reason,
          },
        });
      }
      await this.assertStaffPermission(
        actorUserId,
        context,
        "allocation.manage",
        settlement.allocation.bed.room.floor.building.propertyId,
      );
      const cancelled = await transaction.depositSettlement.update({
        where: { id: settlement.id },
        data: { status: DepositSettlementStatus.CANCELLED },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId: settlement.allocation.bed.room.floor.building.propertyId,
          actorUserId,
          action: "deposit_settlement.cancelled",
          entityType: "DepositSettlement",
          entityId: settlement.id,
          reason,
        },
      });
      return cancelled;
    });
  }

  async recreateSettlementDraft(
    allocationId: string,
    reason: string,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    return this.prisma.$transaction(async (transaction) => {
      const allocation = await transaction.allocation.findFirst({
        where: {
          id: allocationId,
          organizationId: context.organizationId,
          status: AllocationStatus.SETTLEMENT_PENDING,
        },
        include: {
          bed: {
            include: {
              room: {
                include: {
                  floor: {
                    include: { building: { select: { propertyId: true } } },
                  },
                },
              },
            },
          },
        },
      });
      if (!allocation) throw this.notFound();
      await this.assertStaffPermission(
        actorUserId,
        context,
        "allocation.manage",
        allocation.bed.room.floor.building.propertyId,
      );
      return this.createDepositSettlementDraft(
        transaction,
        allocation,
        actorUserId,
        reason,
      );
    });
  }

  async updateSettings(
    input: BillingSettingsDto,
    actorUserId: string,
    reason: string,
  ) {
    const context = this.requireTenant();
    if (
      !(await this.policy.can(actorUserId, "invoice.manage", {
        tenantContext: context,
      }))
    ) {
      throw this.notFound();
    }
    const data: Prisma.OrganizationUpdateInput = {
      ...(input.allowPartialPayments !== undefined
        ? { allowPartialPayments: input.allowPartialPayments }
        : {}),
      ...(input.minPartialAmountPaise !== undefined
        ? { minPartialAmountPaise: BigInt(input.minPartialAmountPaise) }
        : {}),
      ...(input.maxPartialPaymentsPerInvoice !== undefined
        ? { maxPartialPaymentsPerInvoice: input.maxPartialPaymentsPerInvoice }
        : {}),
      ...(input.rentInvoiceLeadDays !== undefined
        ? { rentInvoiceLeadDays: input.rentInvoiceLeadDays }
        : {}),
      ...(input.invoiceGraceDays !== undefined
        ? { invoiceGraceDays: input.invoiceGraceDays }
        : {}),
      ...(input.depositSettlementDeadlineDays !== undefined
        ? { depositSettlementDeadlineDays: input.depositSettlementDeadlineDays }
        : {}),
    };
    return this.prisma.$transaction(async (transaction) => {
      const organization = await transaction.organization.update({
        where: { id: context.organizationId },
        data,
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          actorUserId,
          action: "billing.settings.updated",
          entityType: "Organization",
          entityId: context.organizationId,
          reason,
          metadata: {
            allowPartialPayments: input.allowPartialPayments,
            minPartialAmountPaise: input.minPartialAmountPaise,
            maxPartialPaymentsPerInvoice: input.maxPartialPaymentsPerInvoice,
            rentInvoiceLeadDays: input.rentInvoiceLeadDays,
            invoiceGraceDays: input.invoiceGraceDays,
            depositSettlementDeadlineDays: input.depositSettlementDeadlineDays,
          },
        },
      });
      return organization;
    });
  }

  async listInvoices(actorUserId: string, query: BillingListQueryDto) {
    const context = this.requireTenant();
    const where: Prisma.InvoiceWhereInput = {
      organizationId: context.organizationId,
    };
    let propertyIds: string[] | undefined;

    if (context.roleKey === "resident") {
      where.tenant = { userId: actorUserId };
      if (query.propertyId) {
        const canRead = await this.policy.can(actorUserId, "invoice.read", {
          propertyId: query.propertyId,
          tenantContext: context,
        });
        if (!canRead) throw this.notFound();
        propertyIds = [query.propertyId];
      }
    } else if (context.roleKey === "owner_admin") {
      const canSummarize = await this.policy.can(
        actorUserId,
        "invoice.summary.read",
        { tenantContext: context },
      );
      const canManage = await this.policy.can(actorUserId, "invoice.manage", {
        tenantContext: context,
      });
      if (!canSummarize && !canManage) throw this.notFound();
      if (query.propertyId) {
        const propertyScope = {
          propertyId: query.propertyId,
          tenantContext: context,
        };
        const permitted =
          (await this.policy.can(
            actorUserId,
            "invoice.summary.read",
            propertyScope,
          )) ||
          (await this.policy.can(actorUserId, "invoice.manage", propertyScope));
        if (!permitted) throw this.notFound();
        propertyIds = [query.propertyId];
      }
    } else {
      const candidates = query.propertyId
        ? [query.propertyId]
        : context.propertyIds;
      propertyIds = [];
      for (const propertyId of candidates) {
        const propertyScope = { propertyId, tenantContext: context };
        const permitted =
          (await this.policy.can(
            actorUserId,
            "invoice.summary.read",
            propertyScope,
          )) ||
          (await this.policy.can(actorUserId, "invoice.manage", propertyScope));
        if (permitted) propertyIds.push(propertyId);
      }
      if (propertyIds.length === 0) throw this.notFound();
    }

    if (propertyIds) Object.assign(where, invoicePropertyScope(propertyIds));

    const page = query.page;
    const pageSize = query.limit;
    const [data, total] = await this.prisma.$transaction([
      this.prisma.invoice.findMany({
        where,
        orderBy: { createdAt: "desc" },
        skip: (page - 1) * pageSize,
        take: pageSize,
        include: {
          lines: true,
          tenant: { select: { firstName: true, lastName: true } },
          allocation: {
            include: {
              bed: {
                include: {
                  room: {
                    include: {
                      floor: {
                        include: {
                          building: {
                            include: {
                              property: { select: { id: true, name: true } },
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
        },
      }),
      this.prisma.invoice.count({
        where,
      }),
    ]);
    return { data, page, pageSize, total };
  }

  async listPayments(actorUserId: string, query: BillingListQueryDto) {
    const context = this.requireTenant();
    const propertyIds = await this.accessiblePropertyIds(
      actorUserId,
      context,
      "payment.read",
      query.propertyId,
    );
    const where: Prisma.PaymentWhereInput = {
      organizationId: context.organizationId,
      AND: [
        ...(context.roleKey === "resident"
          ? [{ invoice: { is: { tenant: { is: { userId: actorUserId } } } } }]
          : []),
        ...(propertyIds
          ? [{ invoice: { is: invoicePropertyScope(propertyIds) } }]
          : []),
      ],
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.payment.findMany({
          where,
          orderBy: [{ recordedAt: "desc" }, { id: "desc" }],
          skip,
          take,
          select: {
            id: true,
            invoiceId: true,
            amountPaise: true,
            currency: true,
            status: true,
            provider: true,
            paidAt: true,
            recordedAt: true,
            invoice: {
              select: {
                number: true,
                tenant: { select: { firstName: true, lastName: true } },
              },
            },
            ledgerEntries: {
              where: { type: LedgerEntryType.PAYMENT },
              select: {
                receipt: {
                  select: {
                    id: true,
                    number: true,
                    documentType: true,
                    issuedAt: true,
                  },
                },
              },
            },
          },
        }),
      () => this.prisma.payment.count({ where }),
    );
  }

  async listRefunds(actorUserId: string, query: BillingListQueryDto) {
    const context = this.requireTenant();
    const propertyIds = await this.accessiblePropertyIds(
      actorUserId,
      context,
      "payment.read",
      query.propertyId,
    );
    const where: Prisma.RefundWhereInput = {
      organizationId: context.organizationId,
      AND: [
        ...(context.roleKey === "resident"
          ? [
              {
                payment: {
                  is: {
                    invoice: {
                      is: { tenant: { is: { userId: actorUserId } } },
                    },
                  },
                },
              },
            ]
          : []),
        ...(propertyIds
          ? [
              {
                payment: {
                  is: {
                    invoice: { is: invoicePropertyScope(propertyIds) },
                  },
                },
              },
            ]
          : []),
      ],
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.refund.findMany({
          where,
          orderBy: [{ createdAt: "desc" }, { id: "desc" }],
          skip,
          take,
          select: {
            id: true,
            paymentId: true,
            amountPaise: true,
            currency: true,
            reason: true,
            method: true,
            status: true,
            referenceNumber: true,
            createdAt: true,
            processedAt: true,
            payment: {
              select: {
                invoice: {
                  select: {
                    number: true,
                    tenant: { select: { firstName: true, lastName: true } },
                  },
                },
              },
            },
          },
        }),
      () => this.prisma.refund.count({ where }),
    );
  }

  async getInvoice(invoiceId: string, actorUserId: string) {
    const context = this.requireTenant();
    const invoice = await this.findInvoiceForActor(
      invoiceId,
      actorUserId,
      context,
    );
    if (!invoice) throw this.notFound();
    return invoice;
  }

  async listReceipts(actorUserId: string, page: number, pageSize: number) {
    const context = this.requireTenant();
    if (context.roleKey !== "resident") throw this.notFound();

    const where: Prisma.ReceiptWhereInput = {
      organizationId: context.organizationId,
      ledgerEntry: {
        is: {
          invoice: {
            is: { tenant: { is: { userId: actorUserId } } },
          },
        },
      },
    };
    return paginate(
      page,
      pageSize,
      (skip, take) =>
        this.prisma.receipt.findMany({
          where,
          orderBy: [{ issuedAt: "desc" }, { id: "desc" }],
          skip,
          take,
          select: {
            id: true,
            number: true,
            documentType: true,
            issuedAt: true,
            ledgerEntry: {
              select: {
                amountPaise: true,
                type: true,
                invoice: { select: { id: true, number: true } },
              },
            },
          },
        }),
      () => this.prisma.receipt.count({ where }),
    );
  }

  async getReceipt(receiptId: string, actorUserId: string) {
    const context = this.requireTenant();
    const receipt = await this.prisma.receipt.findFirst({
      where: { id: receiptId, organizationId: context.organizationId },
      include: {
        ledgerEntry: {
          include: {
            invoice: {
              include: {
                lines: true,
                tenant: { select: { userId: true } },
                allocation: {
                  include: {
                    bed: {
                      include: {
                        room: {
                          include: {
                            floor: {
                              include: {
                                building: { select: { propertyId: true } },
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
            payment: true,
            refund: true,
          },
        },
      },
    });
    if (!receipt) throw this.notFound();
    const invoice = receipt.ledgerEntry.invoice;
    if (!invoice) throw this.notFound();
    const propertyId = this.propertyIdOf(invoice.allocation);
    const options = {
      propertyId: propertyId ?? undefined,
      tenantContext: context,
      recordState: { ownerUserId: invoice.tenant?.userId ?? undefined },
    };
    const canRead =
      (await this.policy.can(actorUserId, "payment.read", options)) ||
      (await this.policy.can(actorUserId, "payment.record", options)) ||
      (await this.policy.can(actorUserId, "invoice.manage", options));
    if (!canRead) throw this.notFound();
    return receipt;
  }

  private async processPaymentEvent(
    transaction: DbTransaction,
    providerEventId: string,
    paymentOrderId: string,
    eventType: string,
    entity: Record<string, unknown>,
  ): Promise<void> {
    if (eventType !== "payment.captured" && eventType !== "payment.failed") {
      return;
    }
    const order = await transaction.paymentOrder.findFirst({
      where: { id: paymentOrderId },
      include: { invoice: true },
    });
    if (!order) return;
    const paymentId = this.stringValue(entity.id);
    const amount = this.integerValue(entity.amount);
    const currency = this.stringValue(entity.currency);
    const captureSuccess =
      eventType === "payment.captured" &&
      entity.captured === true &&
      paymentId !== undefined;
    const isFailure = eventType === "payment.failed";
    const amountMismatch =
      captureSuccess &&
      (amount === undefined ||
        !currency ||
        currency !== order.currency ||
        amount < Number(order.amountPaise));
    if (captureSuccess && !amountMismatch && amount !== undefined && currency) {
      await this.lockInvoice(
        transaction,
        order.organizationId,
        order.invoiceId,
      );
    }
    const currentInvoice = captureSuccess
      ? await transaction.invoice.findFirst({
          where: {
            id: order.invoiceId,
            organizationId: order.organizationId,
          },
          select: { status: true },
        })
      : null;
    const cancelledOrder =
      order.status === PaymentOrderStatus.CANCELLED ||
      currentInvoice?.status === InvoiceStatus.CANCELLED;
    const status =
      amountMismatch || cancelledOrder
        ? PaymentAttemptStatus.RECONCILIATION_REQUIRED
        : captureSuccess
          ? PaymentAttemptStatus.CAPTURED
          : isFailure
            ? PaymentAttemptStatus.FAILED
            : PaymentAttemptStatus.RECONCILIATION_REQUIRED;
    await transaction.paymentAttempt.create({
      data: {
        organizationId: order.organizationId,
        paymentOrderId: order.id,
        providerEventId,
        razorpayPaymentId: paymentId,
        eventType,
        status,
        amountPaise: amount && amount > 0 ? BigInt(amount) : null,
        currency,
        signatureVerified: true,
      },
    });

    if (
      !captureSuccess ||
      amountMismatch ||
      amount === undefined ||
      !currency
    ) {
      if (status === PaymentAttemptStatus.RECONCILIATION_REQUIRED) {
        await transaction.paymentOrder.update({
          where: { id: order.id },
          data: { status: PaymentOrderStatus.RECONCILIATION_REQUIRED },
        });
      } else if (isFailure && order.status === PaymentOrderStatus.OPEN) {
        await transaction.paymentOrder.update({
          where: { id: order.id },
          data: { status: PaymentOrderStatus.FAILED },
        });
      }
      return;
    }

    const existing = await transaction.ledgerEntry.findFirst({
      where: { razorpayPaymentId: paymentId },
      select: { id: true },
    });
    if (existing) {
      if (
        !cancelledOrder &&
        order.status !== PaymentOrderStatus.PAID &&
        order.status !== PaymentOrderStatus.OVERPAID
      ) {
        await transaction.paymentOrder.update({
          where: { id: order.id },
          data: { status: PaymentOrderStatus.PAID },
        });
      }
      return;
    }

    const payment = await transaction.payment.create({
      data: {
        organizationId: order.organizationId,
        invoiceId: order.invoiceId,
        paymentOrderId: order.id,
        amountPaise: BigInt(amount),
        currency,
        status: PaymentStatus.PAID,
        provider: "razorpay",
        providerRef: paymentId,
        webhookVerifiedAt: new Date(),
        paidAt: new Date(),
      },
    });
    const ledgerEntry = await transaction.ledgerEntry.create({
      data: {
        organizationId: order.organizationId,
        invoiceId: order.invoiceId,
        paymentId: payment.id,
        type: LedgerEntryType.PAYMENT,
        direction: LedgerDirection.IN,
        amountPaise: BigInt(amount),
        razorpayPaymentId: paymentId,
      },
    });
    await this.issueReceipt(
      transaction,
      order.organizationId,
      ledgerEntry.id,
      "PAYMENT",
    );
    const isOverpayment = BigInt(amount) > order.amountPaise;
    await transaction.paymentOrder.update({
      where: { id: order.id },
      data: {
        status: cancelledOrder
          ? PaymentOrderStatus.RECONCILIATION_REQUIRED
          : isOverpayment
            ? PaymentOrderStatus.OVERPAID
            : PaymentOrderStatus.PAID,
      },
    });
    if (!cancelledOrder) {
      await this.refreshInvoiceStatus(transaction, order.invoice);
    }
    if (isOverpayment || cancelledOrder) {
      await transaction.auditEvent.create({
        data: {
          organizationId: order.organizationId,
          action: cancelledOrder
            ? "payment.captured_after_cancellation"
            : "payment.overpayment",
          entityType: "Payment",
          entityId: payment.id,
          reason: cancelledOrder
            ? "Provider captured an order after its invoice was cancelled"
            : "Provider capture exceeded the authorized order amount",
          metadata: {
            paymentOrderId: order.id,
            orderedAmountPaise: order.amountPaise.toString(),
            capturedAmountPaise: amount.toString(),
            invoiceStatus: currentInvoice?.status,
          },
        },
      });
    }
    if (!cancelledOrder) {
      await this.completeSettlementIfResolved(
        transaction,
        order.invoice.depositSettlementId,
      );
    }
  }

  private async processRefundEvent(
    transaction: DbTransaction,
    providerEventId: string,
    refund: Prisma.RefundGetPayload<{ include: { payment: true } }>,
    eventType: string,
    entity: Record<string, unknown>,
  ): Promise<void> {
    await transaction.$queryRaw`
      SELECT "id" FROM "Refund"
      WHERE "id" = ${refund.id}
        AND "organizationId" = ${refund.organizationId}
      FOR UPDATE
    `;
    const currentRefund = await transaction.refund.findFirst({
      where: {
        id: refund.id,
        organizationId: refund.organizationId,
      },
      include: { payment: true },
    });
    if (!currentRefund) return;
    refund = currentRefund;

    const amount = this.integerValue(entity.amount);
    const currency = this.stringValue(entity.currency);
    const providerPaymentId = this.stringValue(entity.payment_id);
    const providerRefundId = this.stringValue(entity.id);
    const processed = eventType === "refund.processed";
    const failed = eventType === "refund.failed";
    const valid =
      providerRefundId !== undefined &&
      providerPaymentId === refund.payment.providerRef &&
      amount === Number(refund.amountPaise) &&
      currency === refund.payment.currency &&
      (!refund.providerRef || providerRefundId === refund.providerRef);
    const order = refund.payment.paymentOrderId
      ? await transaction.paymentOrder.findFirst({
          where: { id: refund.payment.paymentOrderId },
          select: { id: true },
        })
      : null;
    if (order) {
      await transaction.paymentAttempt.create({
        data: {
          organizationId: refund.organizationId,
          paymentOrderId: order.id,
          providerEventId,
          razorpayPaymentId: providerPaymentId,
          eventType,
          status:
            processed && valid
              ? PaymentAttemptStatus.REFUND_PROCESSED
              : failed && valid && refund.status === RefundStatus.PENDING
                ? PaymentAttemptStatus.REFUND_FAILED
                : PaymentAttemptStatus.RECONCILIATION_REQUIRED,
          amountPaise: amount && amount > 0 ? BigInt(amount) : null,
          currency,
          signatureVerified: true,
        },
      });
    }
    if (!valid) return;
    if (failed && refund.status === RefundStatus.PENDING) {
      await transaction.refund.update({
        where: { id: refund.id },
        data: {
          providerRef: providerRefundId,
          status: RefundStatus.FAILED,
          processedAt: new Date(),
        },
      });
      return;
    }
    if (!processed || refund.status === RefundStatus.COMPLETED) return;
    const updated = await transaction.refund.update({
      where: { id: refund.id },
      data: {
        providerRef: providerRefundId,
        status: RefundStatus.COMPLETED,
        processedAt: new Date(),
      },
    });
    const entry = await transaction.ledgerEntry.create({
      data: {
        organizationId: refund.organizationId,
        invoiceId: refund.payment.invoiceId,
        paymentId: refund.paymentId,
        refundId: refund.id,
        type: LedgerEntryType.REFUND,
        direction: LedgerDirection.OUT,
        amountPaise: refund.amountPaise,
        reason: refund.reason,
        createdByUserId: refund.requestedByUserId,
      },
    });
    await this.issueReceipt(
      transaction,
      refund.organizationId,
      entry.id,
      "REFUND",
    );
    if (refund.payment.invoiceId) {
      const invoice = await transaction.invoice.findFirst({
        where: {
          id: refund.payment.invoiceId,
          organizationId: refund.organizationId,
        },
      });
      if (invoice) await this.refreshInvoiceStatus(transaction, invoice);
    }
    await this.completeSettlementIfResolved(
      transaction,
      updated.depositSettlementId,
    );
  }

  private sanitizeWebhookPayload(
    payload: RazorpayWebhookBody,
  ): Prisma.InputJsonObject {
    const safePayload: Record<string, Prisma.InputJsonValue | null> = {};
    if (payload.payload?.payment?.entity) {
      safePayload.payment = {
        entity: this.sanitizeWebhookEntity(payload.payload.payment.entity, [
          "id",
          "order_id",
          "amount",
          "currency",
          "captured",
          "status",
        ]),
      };
    }
    if (payload.payload?.refund?.entity) {
      safePayload.refund = {
        entity: this.sanitizeWebhookEntity(payload.payload.refund.entity, [
          "id",
          "payment_id",
          "amount",
          "currency",
          "status",
        ]),
      };
    }
    return {
      ...(typeof payload.event === "string" ? { event: payload.event } : {}),
      ...(Object.keys(safePayload).length > 0 ? { payload: safePayload } : {}),
    };
  }

  private sanitizeWebhookEntity(
    entity: Record<string, unknown>,
    fields: readonly string[],
  ): Prisma.InputJsonObject {
    const safe: Record<string, Prisma.InputJsonValue | null> = {};
    for (const field of fields) {
      const value = entity[field];
      if (
        value === null ||
        typeof value === "string" ||
        typeof value === "number" ||
        typeof value === "boolean"
      ) {
        safe[field] = value;
      }
    }
    return safe;
  }

  private async createSettlementRefunds(
    transaction: DbTransaction,
    settlementId: string,
    tenantId: string,
    refundPaise: bigint,
    actorUserId: string,
    reason: string,
  ) {
    if (refundPaise <= 0n) return [];
    const context = this.requireTenant();
    const settlement = await transaction.depositSettlement.findFirst({
      where: {
        id: settlementId,
        organizationId: context.organizationId,
      },
      include: { allocation: { select: { id: true, endedAt: true } } },
    });
    if (!settlement?.allocation.endedAt) throw this.notFound();
    const depositInvoices = await transaction.invoice.findMany({
      where: {
        organizationId: context.organizationId,
        tenantId,
        kind: InvoiceKind.DEPOSIT,
      },
      select: { id: true },
    });
    const cutoff = this.utcDay(settlement.allocation.endedAt);
    const prepaidRentLines = await transaction.invoiceLine.findMany({
      where: {
        organizationId: context.organizationId,
        allocationId: settlement.allocation.id,
        invoice: {
          kind: InvoiceKind.RENT,
          status: InvoiceStatus.CANCELLED,
        },
        OR: [{ periodStart: { gte: cutoff } }, { periodEnd: { gt: cutoff } }],
      },
      select: { invoiceId: true },
    });
    const invoiceIds = [
      ...new Set([
        ...depositInvoices.map(({ id }) => id),
        ...prepaidRentLines.map(({ invoiceId }) => invoiceId),
      ]),
    ];
    const paymentEntries = await transaction.ledgerEntry.findMany({
      where: {
        organizationId: context.organizationId,
        invoiceId: { in: invoiceIds },
        type: LedgerEntryType.PAYMENT,
        direction: LedgerDirection.IN,
        paymentId: { not: null },
      },
      include: { payment: true },
      orderBy: { createdAt: "asc" },
    });
    let remaining = refundPaise;
    const created = [];
    const uniquePayments = new Map(
      paymentEntries
        .filter((entry) => entry.payment !== null)
        .map((entry) => [entry.payment!.id, entry.payment!]),
    );
    for (const payment of uniquePayments.values()) {
      if (remaining <= 0n) break;
      await transaction.$queryRaw`
        SELECT "id" FROM "Payment"
        WHERE "id" = ${payment.id}
          AND "organizationId" = ${context.organizationId}
        FOR UPDATE
      `;
      const prior = await transaction.ledgerEntry.findMany({
        where: {
          organizationId: context.organizationId,
          paymentId: payment.id,
          type: LedgerEntryType.REFUND,
          direction: LedgerDirection.OUT,
        },
        select: { amountPaise: true },
      });
      const pending = await transaction.refund.findMany({
        where: {
          organizationId: context.organizationId,
          paymentId: payment.id,
          status: RefundStatus.PENDING,
        },
        select: { amountPaise: true },
      });
      const available =
        payment.amountPaise -
        prior.reduce((sum, refund) => sum + refund.amountPaise, 0n) -
        pending.reduce((sum, refund) => sum + refund.amountPaise, 0n);
      const amount = available < remaining ? available : remaining;
      if (amount <= 0n) continue;
      const method =
        payment.provider === "razorpay"
          ? RefundMethod.RAZORPAY
          : payment.provider === "bank"
            ? RefundMethod.BANK
            : RefundMethod.CASH;
      if (method === RefundMethod.RAZORPAY && !payment.providerRef) {
        throw this.paymentReconciliationRequired();
      }
      const refund = await transaction.refund.create({
        data: {
          organizationId: context.organizationId,
          paymentId: payment.id,
          amountPaise: amount,
          reason,
          method,
          status: RefundStatus.PENDING,
          requestedByUserId: actorUserId,
          depositSettlementId: settlementId,
          idempotencyKey: `settlement:${settlementId}:${payment.id}`,
        },
        include: { payment: true },
      });
      created.push(refund);
      remaining -= amount;
    }
    if (remaining > 0n) throw this.paymentReconciliationRequired();
    return created;
  }

  private async completeSettlementIfResolved(
    transaction: DbTransaction,
    settlementId: string | null,
  ): Promise<void> {
    if (!settlementId) return;
    const settlement = await transaction.depositSettlement.findFirst({
      where: {
        id: settlementId,
        status: DepositSettlementStatus.APPROVED,
      },
      include: {
        refunds: { select: { status: true } },
        invoice: { select: { id: true, totalPaise: true } },
        allocation: {
          select: { id: true, organizationId: true, endedAt: true },
        },
      },
    });
    if (!settlement) return;
    if (
      settlement.refunds.some(
        (refund) => refund.status !== RefundStatus.COMPLETED,
      )
    ) {
      return;
    }
    if (settlement.invoice) {
      const balance = await this.invoiceBalance(
        transaction,
        settlement.invoice,
      );
      if (balance > 0n) return;
    }
    await transaction.depositSettlement.update({
      where: { id: settlement.id },
      data: { status: DepositSettlementStatus.PAID },
    });
    await transaction.allocation.updateMany({
      where: {
        id: settlement.allocation.id,
        organizationId: settlement.allocation.organizationId,
        status: AllocationStatus.SETTLEMENT_PENDING,
      },
      data: { status: AllocationStatus.ENDED },
    });
  }

  private async createInvoice(
    transaction: DbTransaction,
    input: {
      organizationId: string;
      tenantId: string;
      allocationId: string;
      depositSettlementId?: string;
      kind: InvoiceKind;
      description: string;
      amountPaise: bigint;
      dueAt: Date;
      periodStart?: Date;
      periodEnd?: Date;
    },
  ) {
    const id = `inv_${randomUUID().replace(/-/g, "")}`;
    const invoice = await transaction.invoice.create({
      data: {
        id,
        organizationId: input.organizationId,
        tenantId: input.tenantId,
        allocationId: input.allocationId,
        depositSettlementId: input.depositSettlementId,
        number: `INV-${new Date().getUTCFullYear()}-${id.slice(-10).toUpperCase()}`,
        kind: input.kind,
        status: InvoiceStatus.ISSUED,
        subtotalPaise: input.amountPaise,
        totalPaise: input.amountPaise,
        dueAt: input.dueAt,
        issuedAt: new Date(),
        lines: {
          create: {
            organizationId: input.organizationId,
            allocationId: input.allocationId,
            description: input.description,
            quantity: 1,
            unitPricePaise: input.amountPaise,
            amountPaise: input.amountPaise,
            periodStart: input.periodStart,
            periodEnd: input.periodEnd,
          },
        },
      },
    });
    return invoice;
  }

  private async createRentInvoice(
    transaction: DbTransaction,
    allocation: AllocationBillingSnapshot,
    periodStart: Date,
    periodEnd: Date,
    amountPaise: bigint,
    issueImmediately = false,
  ) {
    const organization = await transaction.organization.findFirst({
      where: { id: allocation.organizationId },
      select: { rentInvoiceLeadDays: true },
    });
    if (!organization) throw this.notFound();
    const dueAt = periodStart;
    const invoice = await this.createInvoice(transaction, {
      organizationId: allocation.organizationId,
      tenantId: allocation.tenantId,
      allocationId: allocation.id,
      kind: InvoiceKind.RENT,
      description: "Rent",
      amountPaise,
      dueAt,
      periodStart,
      periodEnd,
    });
    const issuedAt = new Date(
      periodStart.getTime() -
        organization.rentInvoiceLeadDays * 24 * 60 * 60 * 1000,
    );
    if (issuedAt > new Date() && !issueImmediately) {
      await transaction.invoice.update({
        where: { id: invoice.id },
        data: { status: InvoiceStatus.DRAFT, issuedAt: null },
      });
    }
    await this.applyExistingRentCredits(
      transaction,
      allocation.organizationId,
      allocation.tenantId,
      invoice.id,
    );
    return invoice;
  }

  private async applyRentCredit(
    transaction: DbTransaction,
    organizationId: string,
    tenantId: string,
    invoiceId: string,
    amountPaise: bigint,
    actorUserId?: string,
  ): Promise<void> {
    if (amountPaise <= 0n) return;
    const invoice = await transaction.invoice.findFirst({
      where: { id: invoiceId, organizationId, tenantId },
    });
    if (!invoice) throw this.notFound();
    const entry = await transaction.ledgerEntry.create({
      data: {
        organizationId,
        invoiceId,
        type: LedgerEntryType.ADJUSTMENT,
        direction: LedgerDirection.IN,
        amountPaise,
        reason: "Prepaid rent carried forward from allocation transfer",
        createdByUserId: actorUserId,
      },
    });
    await this.issueReceipt(
      transaction,
      organizationId,
      entry.id,
      "ADJUSTMENT",
    );
    await this.refreshInvoiceStatus(transaction, invoice);
  }

  private async applyExistingRentCredits(
    transaction: DbTransaction,
    organizationId: string,
    tenantId: string,
    targetInvoiceId: string,
  ): Promise<void> {
    const target = await transaction.invoice.findFirst({
      where: {
        id: targetInvoiceId,
        organizationId,
        tenantId,
        kind: InvoiceKind.RENT,
      },
    });
    if (!target) throw this.notFound();
    let targetBalance = await this.invoiceBalance(transaction, target);
    if (targetBalance <= 0n) return;

    const priorInvoices = await transaction.invoice.findMany({
      where: {
        organizationId,
        tenantId,
        kind: InvoiceKind.RENT,
        id: { not: targetInvoiceId },
        status: { not: InvoiceStatus.CANCELLED },
      },
      orderBy: { createdAt: "asc" },
    });
    for (const prior of priorInvoices) {
      if (targetBalance <= 0n) break;
      const adjustments = await transaction.ledgerEntry.findMany({
        where: {
          organizationId,
          invoiceId: prior.id,
          type: LedgerEntryType.ADJUSTMENT,
        },
        select: { amountPaise: true, direction: true },
      });
      const availableCredit = adjustments.reduce(
        (sum, entry) =>
          sum +
          (entry.direction === LedgerDirection.IN
            ? entry.amountPaise
            : -entry.amountPaise),
        0n,
      );
      if (availableCredit <= 0n) continue;
      const amount =
        availableCredit < targetBalance ? availableCredit : targetBalance;
      const reason = `Prepaid rent transferred from invoice ${prior.number}`;
      const debit = await transaction.ledgerEntry.create({
        data: {
          organizationId,
          invoiceId: prior.id,
          type: LedgerEntryType.ADJUSTMENT,
          direction: LedgerDirection.OUT,
          amountPaise: amount,
          reason,
        },
      });
      const credit = await transaction.ledgerEntry.create({
        data: {
          organizationId,
          invoiceId: target.id,
          type: LedgerEntryType.ADJUSTMENT,
          direction: LedgerDirection.IN,
          amountPaise: amount,
          reason,
        },
      });
      await this.issueReceipt(
        transaction,
        organizationId,
        debit.id,
        "ADJUSTMENT",
      );
      await this.issueReceipt(
        transaction,
        organizationId,
        credit.id,
        "ADJUSTMENT",
      );
      await this.refreshInvoiceStatus(transaction, prior);
      await this.refreshInvoiceStatus(transaction, target);
      targetBalance -= amount;
    }
  }

  private async findInvoiceForActor(
    invoiceId: string,
    actorUserId: string,
    context: TenantContextValue,
  ) {
    const invoice = await this.prisma.invoice.findFirst({
      where: { id: invoiceId, organizationId: context.organizationId },
      include: {
        tenant: {
          select: { userId: true, firstName: true, lastName: true },
        },
        lines: true,
        ledgerEntries: {
          include: { payment: true, refund: true, receipt: true },
        },
        allocation: {
          include: {
            bed: {
              include: {
                room: {
                  include: {
                    floor: {
                      include: {
                        building: {
                          include: {
                            property: { select: { id: true, name: true } },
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
      },
    });
    if (!invoice) return null;
    const propertyId = this.propertyIdOf(invoice.allocation);
    const policyOptions = {
      propertyId: propertyId ?? undefined,
      tenantContext: context,
      recordState: { ownerUserId: invoice.tenant?.userId ?? undefined },
    };
    const canRead = await this.policy.can(
      actorUserId,
      "invoice.read",
      policyOptions,
    );
    const canRecordPayment = await this.policy.can(
      actorUserId,
      "payment.record",
      policyOptions,
    );
    const canManageInvoice = await this.policy.can(
      actorUserId,
      "invoice.manage",
      policyOptions,
    );
    if (!canRead && !canRecordPayment && !canManageInvoice) return null;
    return { ...invoice, propertyId };
  }

  private async assertCanPayInvoice(
    actorUserId: string,
    context: TenantContextValue,
    invoice: { tenant: { userId: string | null } | null },
    propertyId: string | null,
  ) {
    if (invoice.tenant?.userId === actorUserId) return;
    await this.assertStaffPermission(
      actorUserId,
      context,
      "payment.record",
      propertyId,
    );
  }

  private async assertStaffPermission(
    actorUserId: string,
    context: TenantContextValue,
    permission: "payment.record" | "payment.refund" | "allocation.manage",
    propertyId: string | null,
  ) {
    if (
      !(await this.policy.can(actorUserId, permission, {
        propertyId: propertyId ?? undefined,
        tenantContext: context,
      }))
    ) {
      throw this.notFound();
    }
  }

  private async accessiblePropertyIds(
    actorUserId: string,
    context: TenantContextValue,
    permission: "payment.read",
    requestedPropertyId?: string,
  ): Promise<string[] | undefined> {
    if (context.roleKey === "owner_admin") {
      if (
        requestedPropertyId &&
        !(await this.policy.can(actorUserId, permission, {
          propertyId: requestedPropertyId,
          tenantContext: context,
        }))
      ) {
        throw this.notFound();
      }
      return requestedPropertyId ? [requestedPropertyId] : undefined;
    }

    const candidates = requestedPropertyId
      ? [requestedPropertyId]
      : context.propertyIds;
    const allowed = (
      await Promise.all(
        candidates.map(async (propertyId) =>
          (await this.policy.can(actorUserId, permission, {
            propertyId,
            tenantContext: context,
          }))
            ? propertyId
            : null,
        ),
      )
    ).filter((propertyId): propertyId is string => propertyId !== null);
    if (allowed.length === 0) throw this.notFound();
    return allowed;
  }

  private async propertyIdForInvoice(
    transaction: DbTransaction,
    invoiceId: string,
    organizationId: string,
  ): Promise<string | null> {
    const invoice = await transaction.invoice.findFirst({
      where: { id: invoiceId, organizationId },
      include: {
        allocation: {
          include: {
            bed: {
              include: {
                room: {
                  include: {
                    floor: {
                      include: { building: { select: { propertyId: true } } },
                    },
                  },
                },
              },
            },
          },
        },
      },
    });
    return this.propertyIdOf(invoice?.allocation ?? null);
  }

  private propertyIdOf(
    allocation: {
      bed: {
        room: {
          floor: { building: { propertyId: string } };
        };
      };
    } | null,
  ): string | null {
    return allocation?.bed.room.floor.building.propertyId ?? null;
  }

  private async invoiceBalance(
    transaction: DbTransaction,
    invoice: { id: string; organizationId?: string; totalPaise: bigint },
  ): Promise<bigint> {
    const entries = await transaction.ledgerEntry.findMany({
      where: {
        invoiceId: invoice.id,
        ...(invoice.organizationId
          ? { organizationId: invoice.organizationId }
          : {}),
      },
      select: { amountPaise: true, direction: true },
    });
    const paid = entries.reduce(
      (sum, entry) =>
        sum +
        (entry.direction === LedgerDirection.IN
          ? entry.amountPaise
          : -entry.amountPaise),
      0n,
    );
    return invoice.totalPaise - paid;
  }

  async getInvoiceOutstandingPaise(
    organizationId: string,
    invoiceId: string,
  ): Promise<bigint> {
    return this.prisma.$transaction(async (transaction) => {
      const invoice = await transaction.invoice.findFirst({
        where: { id: invoiceId, organizationId },
        select: { id: true, totalPaise: true, organizationId: true },
      });
      if (!invoice) return 0n;
      return (
        invoice.totalPaise - (await this.invoiceBalance(transaction, invoice))
      );
    });
  }

  private async enqueueRentInvoice(
    organization: { id: string; name: string },
    allocation: {
      id: string;
      tenantId: string;
      tenant?: { email: string | null; firstName: string; lastName: string };
      bed?: {
        room: {
          floor: {
            building: {
              propertyId: string;
              property: { name: string };
            };
          };
        };
      };
    },
    invoiceId: string,
  ): Promise<void> {
    if (!this.notifications) return;
    const tenant = allocation.tenant;
    if (!tenant?.email) return;
    const propertyId = allocation.bed?.room.floor.building.propertyId;
    if (!propertyId) return;
    try {
      await this.notifications.enqueue({
        organizationId: organization.id,
        propertyId,
        tenantId: allocation.tenantId,
        invoiceId,
        allocationId: allocation.id,
        channel: NotificationChannel.EMAIL,
        type: NotificationType.RENT_INVOICE,
        idempotencyKey: notificationKey.rentInvoice(invoiceId),
        payload: {
          recipient: tenant.email,
          templateName: "rent-invoice",
          params: {
            tenantName: `${tenant.firstName} ${tenant.lastName}`.trim(),
            propertyName:
              allocation.bed?.room.floor.building.property.name ?? "Property",
            businessName: organization.name,
          },
        },
      });
    } catch {
      return;
    }
  }

  private async invoiceNetPaid(
    transaction: DbTransaction,
    organizationId: string,
    invoiceId: string,
  ): Promise<bigint> {
    const invoice = await transaction.invoice.findFirst({
      where: { id: invoiceId, organizationId },
      select: { id: true, totalPaise: true, organizationId: true },
    });
    if (!invoice) return 0n;
    return (
      invoice.totalPaise - (await this.invoiceBalance(transaction, invoice))
    );
  }

  private async netForInvoices(
    transaction: DbTransaction,
    organizationId: string,
    invoiceIds: string[],
  ): Promise<bigint> {
    if (invoiceIds.length === 0) return 0n;
    const entries = await transaction.ledgerEntry.findMany({
      where: {
        organizationId,
        invoiceId: { in: invoiceIds },
      },
      select: { amountPaise: true, direction: true },
    });
    return entries.reduce(
      (sum, entry) =>
        sum +
        (entry.direction === LedgerDirection.IN
          ? entry.amountPaise
          : -entry.amountPaise),
      0n,
    );
  }

  private async refreshInvoiceStatus(
    transaction: DbTransaction,
    invoice: {
      id: string;
      organizationId: string;
      totalPaise: bigint;
      dueAt?: Date | null;
    },
    now = new Date(),
  ) {
    const existing = await transaction.invoice.findFirst({
      where: { id: invoice.id, organizationId: invoice.organizationId },
      select: { status: true },
    });
    if (!existing || existing.status === InvoiceStatus.CANCELLED) return;
    const balance = await this.invoiceBalance(transaction, invoice);
    const organization = await transaction.organization.findFirst({
      where: { id: invoice.organizationId },
      select: { invoiceGraceDays: true },
    });
    if (!organization) throw this.notFound();
    const overdueAt = invoice.dueAt
      ? new Date(
          invoice.dueAt.getTime() +
            organization.invoiceGraceDays * 24 * 60 * 60 * 1000,
        )
      : null;
    const status =
      balance <= 0n
        ? InvoiceStatus.PAID
        : overdueAt && overdueAt < now
          ? InvoiceStatus.OVERDUE
          : balance < invoice.totalPaise
            ? InvoiceStatus.PARTIALLY_PAID
            : InvoiceStatus.ISSUED;
    await transaction.invoice.update({
      where: { id: invoice.id },
      data: { status },
    });
  }

  private async issueReceipt(
    transaction: DbTransaction,
    organizationId: string,
    ledgerEntryId: string,
    documentType: "PAYMENT" | "REFUND" | "ADJUSTMENT",
  ) {
    const rows = await transaction.$queryRaw<Array<{ number: bigint }>>`
      UPDATE "Organization"
      SET "nextReceiptNumber" = "nextReceiptNumber" + 1
      WHERE "id" = ${organizationId}
      RETURNING "nextReceiptNumber" - 1 AS "number"
    `;
    if (rows.length !== 1) throw this.notFound();
    return transaction.receipt.create({
      data: {
        organizationId,
        ledgerEntryId,
        number: rows[0].number,
        documentType,
      },
    });
  }

  private async lockInvoice(
    transaction: DbTransaction,
    organizationId: string,
    invoiceId: string,
  ): Promise<void> {
    const rows = await transaction.$queryRaw<Array<{ id: string }>>`
      SELECT "id" FROM "Invoice"
      WHERE "id" = ${invoiceId}
        AND "organizationId" = ${organizationId}
      FOR UPDATE
    `;
    if (rows.length !== 1) throw this.notFound();
  }

  private async cancelOpenOrdersForInvoice(
    transaction: DbTransaction,
    organizationId: string,
    invoiceId: string,
  ): Promise<void> {
    const unresolved = await transaction.paymentOrder.findFirst({
      where: {
        organizationId,
        invoiceId,
        status: PaymentOrderStatus.RECONCILIATION_REQUIRED,
      },
      select: { id: true },
    });
    if (unresolved) throw this.paymentReconciliationRequired();
    await transaction.paymentOrder.updateMany({
      where: {
        organizationId,
        invoiceId,
        status: {
          in: [PaymentOrderStatus.CREATING, PaymentOrderStatus.OPEN],
        },
      },
      data: { status: PaymentOrderStatus.CANCELLED },
    });
  }

  private paymentOrderResponse(order: {
    id: string;
    razorpayOrderId: string | null;
    amountPaise: bigint;
    currency: string;
    expiresAt: Date;
  }) {
    return {
      id: order.id,
      razorpayOrderId: order.razorpayOrderId,
      amountPaise: order.amountPaise,
      currency: order.currency,
      expiresAt: order.expiresAt,
      keyId: this.razorpay.publicKeyId,
    };
  }

  private requireTenant(): TenantContextValue {
    const context = this.tenantContext.current();
    if (!context) throw this.notFound();
    return context;
  }

  private utcDay(value: Date): Date {
    return new Date(
      Date.UTC(value.getUTCFullYear(), value.getUTCMonth(), value.getUTCDate()),
    );
  }

  private stringValue(value: unknown): string | undefined {
    return typeof value === "string" && value.length > 0 ? value : undefined;
  }

  private integerValue(value: unknown): number | undefined {
    return typeof value === "number" && Number.isSafeInteger(value)
      ? value
      : undefined;
  }

  private isUniqueViolation(error: unknown): boolean {
    return (
      error instanceof Prisma.PrismaClientKnownRequestError &&
      error.code === "P2002"
    );
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      "Resource not found",
    );
  }

  private invalidInput(message: string): AppException {
    return new AppException(
      HttpStatus.BAD_REQUEST,
      AppErrorCode.VALIDATION_FAILED,
      message,
    );
  }

  private invoiceNotPayable(): AppException {
    return new AppException(
      HttpStatus.CONFLICT,
      AppErrorCode.INVOICE_NOT_PAYABLE,
      "Invoice does not have a payable balance",
    );
  }

  private paymentOrderConflict(): AppException {
    return new AppException(
      HttpStatus.CONFLICT,
      AppErrorCode.PAYMENT_ORDER_CONFLICT,
      "Payment order conflicts with an existing order",
    );
  }

  private paymentReconciliationRequired(): AppException {
    return new AppException(
      HttpStatus.CONFLICT,
      AppErrorCode.PAYMENT_RECONCILIATION_REQUIRED,
      "Payment requires reconciliation before it can be completed",
    );
  }
}
