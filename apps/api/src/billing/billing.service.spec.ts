import { InvoiceStatus, PaymentOrderStatus } from "../prisma/generated-prisma";
import { AppException } from "../common/app-exception";
import { BillingService } from "./billing.service";
import { BillingListQueryDto } from "./dto/billing-list.dto";

describe("BillingService payment and refund lists", () => {
  it("scopes payment records by the authenticated organization and property", async () => {
    const context = {
      userId: "owner-a",
      membershipId: "membership-a",
      roleId: "role-owner",
      organizationId: "org-a",
      roleKey: "owner_admin",
      propertyIds: [],
    };
    const prisma = {
      payment: {
        findMany: jest.fn().mockResolvedValue([]),
        count: jest.fn().mockResolvedValue(0),
      },
    };
    const policy = { can: jest.fn().mockResolvedValue(true) };
    const service = new BillingService(
      prisma as never,
      { current: () => context } as never,
      policy as never,
      {} as never,
    );

    await service.listPayments("owner-a", {
      page: 1,
      limit: 10,
      propertyId: "property-a",
    } as BillingListQueryDto);

    expect(prisma.payment.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        select: expect.objectContaining({
          invoiceId: true,
          ledgerEntries: expect.objectContaining({
            where: { type: "PAYMENT" },
          }),
        }),
        where: expect.objectContaining({
          organizationId: "org-a",
          AND: expect.arrayContaining([
            expect.objectContaining({
              invoice: expect.objectContaining({
                is: expect.objectContaining({
                  allocation: expect.any(Object),
                }),
              }),
            }),
          ]),
        }),
      }),
    );
    expect(policy.can).toHaveBeenCalledWith(
      "owner-a",
      "payment.read",
      expect.objectContaining({
        propertyId: "property-a",
        tenantContext: context,
      }),
    );
  });
});

describe("BillingService invoice list property scope", () => {
  it("filters invoices to the requested property after checking scoped permission", async () => {
    const context = {
      userId: "manager-a",
      membershipId: "membership-a",
      roleId: "role-manager",
      organizationId: "org-a",
      roleKey: "manager",
      propertyIds: ["property-a", "property-b"],
    };
    const invoice = {
      findMany: jest.fn().mockResolvedValue([]),
      count: jest.fn().mockResolvedValue(0),
    };
    const prisma = {
      invoice,
      $transaction: jest.fn((queries: Promise<unknown>[]) =>
        Promise.all(queries),
      ),
    };
    const policy = {
      can: jest.fn(
        (
          _user: string,
          permission: string,
          options: { propertyId?: string },
        ) =>
          Promise.resolve(
            options.propertyId === "property-a" &&
              permission === "invoice.summary.read",
          ),
      ),
    };
    const service = new BillingService(
      prisma as never,
      { current: () => context } as never,
      policy as never,
      {} as never,
    );

    await service.listInvoices("manager-a", {
      page: 1,
      limit: 10,
      propertyId: "property-a",
    });

    expect(invoice.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        include: expect.objectContaining({
          tenant: { select: { firstName: true, lastName: true } },
          allocation: expect.any(Object),
        }),
        where: expect.objectContaining({
          organizationId: "org-a",
          allocation: expect.objectContaining({
            is: expect.objectContaining({
              bed: expect.any(Object),
            }),
          }),
        }),
      }),
    );
    expect(
      JSON.stringify(invoice.findMany.mock.calls[0][0].where.allocation),
    ).toContain('"propertyId":{"in":["property-a"]}');
    expect(policy.can).toHaveBeenCalledWith(
      "manager-a",
      "invoice.summary.read",
      expect.objectContaining({
        propertyId: "property-a",
        tenantContext: context,
      }),
    );
  });

  it("returns not found for a property outside the user's scope", async () => {
    const context = {
      userId: "manager-a",
      membershipId: "membership-a",
      roleId: "role-manager",
      organizationId: "org-a",
      roleKey: "manager",
      propertyIds: ["property-a"],
    };
    const invoice = {
      findMany: jest.fn(),
      count: jest.fn(),
    };
    const prisma = {
      invoice,
      $transaction: jest.fn(),
    };
    const policy = {
      can: jest.fn((_user: string, _permission: string, options: { propertyId?: string }) =>
        Promise.resolve(options.propertyId === undefined),
      ),
    };
    const service = new BillingService(
      prisma as never,
      { current: () => context } as never,
      policy as never,
      {} as never,
    );

    await expect(
      service.listInvoices("manager-a", {
        page: 1,
        limit: 10,
        propertyId: "property-b",
      }),
    ).rejects.toMatchObject({ status: 404 });
    expect(invoice.findMany).not.toHaveBeenCalled();
  });
});

describe("BillingService resident receipts", () => {
  it("lists only receipts linked to the authenticated resident invoices", async () => {
    const context = {
      userId: "resident-a",
      membershipId: "membership-a",
      roleId: "resident-role",
      organizationId: "org-a",
      roleKey: "resident",
      propertyIds: ["property-a"],
    };
    const receipt = {
      id: "receipt-a",
      number: 10n,
      documentType: "PAYMENT",
      ledgerEntry: { amountPaise: 10000n },
    };
    const prisma = {
      receipt: {
        findMany: jest.fn().mockResolvedValue([receipt]),
        count: jest.fn().mockResolvedValue(1),
      },
    };
    const service = new BillingService(
      prisma as never,
      { current: () => context } as never,
      {} as never,
      {} as never,
    );

    await expect(
      service.listReceipts("resident-a", 1, 20),
    ).resolves.toMatchObject({
      data: [receipt],
      total: 1,
    });
    expect(prisma.receipt.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: {
          organizationId: "org-a",
          ledgerEntry: {
            is: {
              invoice: {
                is: { tenant: { is: { userId: "resident-a" } } },
              },
            },
          },
        },
      }),
    );
  });

  it("does not expose the resident receipt list to other roles", async () => {
    const prisma = {
      receipt: {
        findMany: jest.fn(),
        count: jest.fn(),
      },
    };
    const service = new BillingService(
      prisma as never,
      {
        current: () => ({
          userId: "manager-a",
          membershipId: "membership-a",
          roleId: "manager-role",
          organizationId: "org-a",
          roleKey: "manager",
          propertyIds: ["property-a"],
        }),
      } as never,
      {} as never,
      {} as never,
    );

    await expect(
      service.listReceipts("manager-a", 1, 20),
    ).rejects.toMatchObject({
      status: 404,
    });
    expect(prisma.receipt.findMany).not.toHaveBeenCalled();
  });
});

describe("BillingService payment orders", () => {
  const context = {
    userId: "resident-a",
    membershipId: "membership-a",
    roleId: "resident-role",
    organizationId: "org-a",
    roleKey: "resident",
    propertyIds: ["property-a"],
  };
  const invoice = {
    id: "invoice-a",
    organizationId: "org-a",
    tenantId: "tenant-a",
    allocationId: "allocation-a",
    status: InvoiceStatus.ISSUED,
    totalPaise: 10000n,
    dueAt: new Date("2025-01-01T00:00:00.000Z"),
    tenant: { userId: "resident-a" },
    lines: [],
    allocation: {
      bed: {
        room: {
          floor: {
            building: { propertyId: "property-a" },
          },
        },
      },
    },
  };

  function createService(allowPartialPayments: boolean) {
    const createdOrder = {
      id: "order-a",
      amountPaise: 10000n,
      currency: "INR",
      expiresAt: new Date("2025-01-01T00:30:00.000Z"),
      status: PaymentOrderStatus.CREATING,
      razorpayOrderId: null,
    };
    const transaction = {
      $queryRaw: jest.fn().mockResolvedValue([{ id: invoice.id }]),
      invoice: { findFirst: jest.fn().mockResolvedValue(invoice) },
      organization: {
        findFirst: jest.fn().mockResolvedValue({
          allowPartialPayments,
          minPartialAmountPaise: 100n,
          maxPartialPaymentsPerInvoice: null,
        }),
      },
      paymentOrder: {
        findFirst: jest.fn().mockResolvedValue(null),
        findMany: jest.fn().mockResolvedValue([]),
        create: jest.fn().mockResolvedValue(createdOrder),
        update: jest.fn().mockResolvedValue({
          ...createdOrder,
          status: PaymentOrderStatus.OPEN,
          razorpayOrderId: "rzp-order-a",
        }),
      },
      ledgerEntry: { findMany: jest.fn().mockResolvedValue([]) },
      payment: { count: jest.fn().mockResolvedValue(0) },
    };
    const prisma = {
      invoice: { findFirst: jest.fn().mockResolvedValue(invoice) },
      $transaction: jest.fn((callback: (tx: typeof transaction) => unknown) =>
        callback(transaction),
      ),
      paymentOrder: {
        update: jest.fn().mockResolvedValue({
          ...createdOrder,
          status: PaymentOrderStatus.OPEN,
          razorpayOrderId: "rzp-order-a",
        }),
      },
    };
    const razorpay = {
      publicKeyId: "rzp_test_public",
      createOrder: jest.fn().mockResolvedValue({
        id: "rzp-order-a",
        amount: 10000,
        currency: "INR",
      }),
    };
    const service = new BillingService(
      prisma as never,
      { current: () => context } as never,
      { can: jest.fn().mockResolvedValue(true) } as never,
      razorpay as never,
    );
    return { service, prisma, transaction, razorpay };
  }

  it("rejects a client-supplied partial amount while partial payments are disabled", async () => {
    const { service, transaction, razorpay } = createService(false);

    try {
      await service.createPaymentOrder(
        {
          invoiceId: invoice.id,
          idempotencyKey: "partial-payment-key",
          amountPaise: "5000",
        },
        "resident-a",
      );
      throw new Error("Expected partial payment to be rejected");
    } catch (error) {
      expect(error).toBeInstanceOf(AppException);
      if (!(error instanceof AppException)) throw error;
      expect(error.getResponse()).toMatchObject({
        code: "PARTIAL_PAYMENT_NOT_ALLOWED",
      });
    }

    expect(transaction.paymentOrder.create).not.toHaveBeenCalled();
    expect(razorpay.createOrder).not.toHaveBeenCalled();
  });

  it("computes a full order amount from the invoice balance on the server", async () => {
    const { service, razorpay } = createService(false);

    await expect(
      service.createPaymentOrder(
        { invoiceId: invoice.id, idempotencyKey: "full-payment-key" },
        "resident-a",
      ),
    ).resolves.toMatchObject({
      amountPaise: 10000n,
      razorpayOrderId: "rzp-order-a",
      keyId: "rzp_test_public",
    });

    expect(razorpay.createOrder).toHaveBeenCalledWith(10000n, "order-a");
  });
});

describe("BillingService refund webhooks", () => {
  it("rejects an invalid webhook signature before writing payment state", async () => {
    const prisma = {
      $transaction: jest.fn(),
      payment: { create: jest.fn() },
    };
    const razorpay = {
      verifyWebhookSignature: jest.fn().mockReturnValue(false),
    };
    const service = new BillingService(
      prisma as never,
      {} as never,
      {} as never,
      razorpay as never,
    );
    const rawBody = Buffer.from(
      JSON.stringify({
        event: "payment.captured",
        payload: { payment: { entity: { id: "rzp-payment-a" } } },
      }),
    );

    await expect(
      service.processWebhook(rawBody, "event-a", "invalid"),
    ).rejects.toBeInstanceOf(AppException);

    expect(razorpay.verifyWebhookSignature).toHaveBeenCalledWith(
      rawBody,
      "invalid",
    );
    expect(prisma.$transaction).not.toHaveBeenCalled();
    expect(prisma.payment.create).not.toHaveBeenCalled();
  });

  it("does not downgrade a completed refund from a late failure event", async () => {
    const completedRefund = {
      id: "refund-a",
      organizationId: "org-a",
      paymentId: "payment-a",
      amountPaise: 10000n,
      currency: "INR",
      status: "COMPLETED",
      providerRef: "rzp-refund-a",
      depositSettlementId: null,
      requestedByUserId: "user-a",
      payment: {
        id: "payment-a",
        providerRef: "rzp-payment-a",
        paymentOrderId: null,
        invoiceId: "invoice-a",
        currency: "INR",
      },
    };
    const transaction = {
      $queryRaw: jest.fn().mockResolvedValue([{ id: "refund-a" }]),
      providerEvent: {
        create: jest.fn().mockResolvedValue({ id: "provider-event-a" }),
      },
      refund: {
        findFirst: jest.fn().mockResolvedValue(completedRefund),
        update: jest.fn(),
      },
    };
    const prisma = {
      paymentOrder: { findFirst: jest.fn().mockResolvedValue(null) },
      refund: { findFirst: jest.fn().mockResolvedValue(completedRefund) },
      $transaction: jest.fn((callback: (tx: typeof transaction) => unknown) =>
        callback(transaction),
      ),
    };
    const service = new BillingService(
      prisma as never,
      { current: jest.fn() } as never,
      {} as never,
      { verifyWebhookSignature: jest.fn().mockReturnValue(true) } as never,
    );
    const rawBody = Buffer.from(
      JSON.stringify({
        event: "refund.failed",
        payload: {
          refund: {
            entity: {
              id: "rzp-refund-a",
              payment_id: "rzp-payment-a",
              amount: 10000,
              currency: "INR",
              status: "failed",
              contact: "must-not-be-persisted",
            },
          },
        },
      }),
    );

    await expect(
      service.processWebhook(rawBody, "event-a", "verified"),
    ).resolves.toEqual({ received: true });

    expect(transaction.refund.update).not.toHaveBeenCalled();
    const savedPayload =
      transaction.providerEvent.create.mock.calls[0][0].data.rawPayload;
    expect(savedPayload.payload.refund.entity).not.toHaveProperty("contact");
  });
});
