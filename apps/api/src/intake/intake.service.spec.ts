import "reflect-metadata";
import { IntakeRequestStatus, LeadStatus } from "../prisma/generated-prisma";
import { PolicyService } from "../authorization/policy.service";
import { PrismaService } from "../prisma/prisma.service";
import { TenantContextService } from "../tenant/tenant-context.service";
import { AllocationService } from "../allocation/allocation.service";
import { GoogleSheetsService } from "./google-sheets.service";
import {
  IntakeService,
  intakeRowKeyFor,
  parseSheetDate,
  validateSheetRows,
} from "./intake.service";
import { IntakeWorkspaceTab } from "./dto/intake-workspace.dto";

interface IntakeTransaction {
  intakeRequest: {
    updateMany: jest.Mock;
    createManyAndReturn: jest.Mock;
    findMany: jest.Mock;
    findFirst?: jest.Mock;
    findFirstOrThrow?: jest.Mock;
  };
  tenant: { create: jest.Mock; findFirst?: jest.Mock };
  lead?: { findFirst: jest.Mock; updateMany: jest.Mock };
  auditEvent: { create: jest.Mock; createMany: jest.Mock };
}

describe("IntakeService", () => {
  const context = {
    userId: "owner-a",
    membershipId: "membership-a",
    roleId: "role-owner",
    organizationId: "org-a",
    roleKey: "owner_admin",
    propertyIds: [] as string[],
  };
  const headers = [
    "Timestamp",
    "First name",
    "Last name",
    "Phone",
    "Email",
    "Expected move-in date",
    "Expected move-out date",
    "Government ID",
    "Notes",
  ];
  const validRow = [
    "2026-03-01T10:00:00Z",
    "Aanya",
    "Sharma",
    "9876543210",
    "aanya@example.test",
    "2026-04-01",
    "2026-05-01",
    "https://drive.google.com/file/d/id-proof/view",
    "Near campus",
  ];
  const propertyA = {
    id: "property-a",
    organizationId: "org-a",
    googleSheetUrl: "https://docs.google.com/spreadsheets/d/sheet-a",
  };
  const sheetResult = (rows: unknown[][], locale = "en_US") => ({
    rows,
    locale,
  });

  it("parses ISO, localized, and Google serial dates and rejects invalid move-out ranges", () => {
    expect(parseSheetDate("2026-04-01")?.toISOString()).toBe(
      "2026-04-01T00:00:00.000Z",
    );
    expect(parseSheetDate("2026-04-01T10:30:00Z")?.toISOString()).toBe(
      "2026-04-01T10:30:00.000Z",
    );
    expect(parseSheetDate("31/01/2026", "en_US")?.toISOString()).toBe(
      "2026-01-31T00:00:00.000Z",
    );
    expect(parseSheetDate("03/04/2026", "en_US")?.toISOString()).toBe(
      "2026-03-04T00:00:00.000Z",
    );
    expect(parseSheetDate("03/04/2026", "en_GB")?.toISOString()).toBe(
      "2026-04-03T00:00:00.000Z",
    );
    expect(parseSheetDate("46082")?.toISOString()).toBe(
      "2026-03-01T00:00:00.000Z",
    );
    expect(parseSheetDate("2026-02-31")).toBeNull();

    const invalidMoveOut = [...validRow];
    invalidMoveOut[6] = validRow[5];
    const [request] = validateSheetRows([headers, invalidMoveOut]);
    expect(request.validationErrors).toContain(
      "Expected move-out date must be after Expected move-in date",
    );
  });

  function createService(
    options: {
      contextValue?: typeof context;
      transaction?: IntakeTransaction;
      createForIntake?: jest.Mock;
      emailConfigured?: boolean;
      notifications?: { enqueue: jest.Mock };
    } = {},
  ) {
    const transaction: IntakeTransaction = options.transaction ?? {
      intakeRequest: {
        updateMany: jest.fn().mockResolvedValue({ count: 0 }),
        createManyAndReturn: jest.fn().mockResolvedValue([]),
        findMany: jest.fn().mockResolvedValue([]),
        findFirst: jest.fn(),
      },
      tenant: { create: jest.fn() },
      auditEvent: {
        create: jest.fn(),
        createMany: jest.fn().mockResolvedValue({ count: 0 }),
      },
    };
    const prisma = {
      $transaction: jest.fn(
        (operation: (tx: IntakeTransaction) => Promise<unknown>) =>
          operation(transaction),
      ),
      property: {
        findMany: jest.fn().mockResolvedValue([]),
        findFirst: jest.fn(),
        findFirstOrThrow: jest.fn(),
        updateMany: jest.fn().mockResolvedValue({ count: 1 }),
      },
      allocation: {
        findFirst: jest.fn().mockResolvedValue({
          tenant: { firstName: "Aanya", lastName: "Sharma" },
          bed: {
            name: "Bed 1",
            room: {
              name: "Room 1",
              floor: {
                building: { property: { name: "Oak House" } },
              },
            },
          },
        }),
        findMany: jest.fn().mockResolvedValue([]),
      },
      organization: {
        findFirst: jest.fn().mockResolvedValue({ name: "Oak Tree Homes" }),
      },
      intakeRequest: {
        findMany: jest.fn().mockResolvedValue([]),
        count: jest.fn().mockResolvedValue(0),
        findFirst: jest.fn(),
      },
      auditEvent: { create: jest.fn().mockResolvedValue({}) },
    };
    const tenantContext = {
      current: () => options.contextValue ?? context,
    };
    const policy = { can: jest.fn().mockResolvedValue(true) };
    const sheets = {
      isConfigured: jest.fn().mockReturnValue(true),
      readRows: jest.fn().mockResolvedValue([]),
    };
    const allocations = {
      createForIntake:
        options.createForIntake ??
        jest.fn().mockResolvedValue({ id: "allocation-a" }),
    };
    const notificationQueue = { add: jest.fn().mockResolvedValue({}) };
    const email = {
      isConfigured: jest.fn().mockReturnValue(options.emailConfigured ?? false),
      sendIntakeApproved: jest.fn(),
      sendIntakeRejected: jest.fn(),
    };
    return {
      service: new IntakeService(
        prisma as unknown as PrismaService,
        tenantContext as unknown as TenantContextService,
        policy as unknown as PolicyService,
        sheets as unknown as GoogleSheetsService,
        allocations as unknown as AllocationService,
        notificationQueue as never,
        email as never,
        options.notifications as never,
      ),
      prisma,
      transaction,
      policy,
      sheets,
      allocations,
      notificationQueue,
      email,
      property: prisma.property,
      auditEvent: prisma.auditEvent,
    };
  }

  it("deduplicates duplicate sheet rows, hashes timestamp and email, and stores only expected columns", async () => {
    const createdRequest = {
      id: "intake-a",
      organizationId: "org-a",
      propertyId: "property-a",
      sheetRowKey: intakeRowKeyFor(validRow[0], validRow[4]),
      validationErrors: [],
    };
    const { service, transaction, sheets } = createService();
    sheets.readRows.mockResolvedValue(
      sheetResult([
        [...headers, "Aadhaar"],
        [...validRow, "must-not-be-saved"],
        [...validRow, "different-extra-value"],
      ]),
    );
    transaction.intakeRequest.createManyAndReturn.mockResolvedValue([
      createdRequest,
    ]);

    await expect(service.syncProperty(propertyA)).resolves.toBe(1);

    const createInput =
      transaction.intakeRequest.createManyAndReturn.mock.calls[0][0];
    expect(createInput.data).toHaveLength(1);
    expect(createInput.skipDuplicates).toBe(true);
    expect(createInput.data[0]).toMatchObject({
      organizationId: "org-a",
      propertyId: "property-a",
      sheetRowKey: intakeRowKeyFor(validRow[0], validRow[4]),
      rawData: {
        Timestamp: validRow[0],
        Email: validRow[4],
        Notes: validRow[8],
      },
    });

    expect(createInput.data[0].rawData).not.toHaveProperty("Aadhaar");
    expect(transaction.auditEvent.createMany).toHaveBeenCalledWith(
      expect.objectContaining({
        data: [
          expect.objectContaining({
            action: "intake.imported",
            entityId: "intake-a",
          }),
        ],
      }),
    );
  });

  it("never exposes the Government ID URL from intake list responses", async () => {
    const { service, prisma } = createService();
    prisma.intakeRequest.findMany.mockResolvedValue([
      {
        id: "intake-a",
        rawData: {
          Timestamp: validRow[0],
          "First name": validRow[1],
          "Last name": validRow[2],
          Phone: validRow[3],
          Email: validRow[4],
          "Expected move-in date": validRow[5],
          "Expected move-out date": validRow[6],
          "Government ID": validRow[7],
          Notes: validRow[8],
        },
        validationErrors: [],
      },
    ]);
    prisma.intakeRequest.count.mockResolvedValue(1);

    const result = await service.list(
      "property-a",
      { page: 1, limit: 20 },
      "owner-a",
    );

    expect(result.data[0].rawData).not.toHaveProperty("Government ID");
    expect(JSON.stringify(result)).not.toContain("drive.google.com");
  });

  it("queues two-day move-out reminders for tenant and property recipients", async () => {
    const { service, prisma, notificationQueue } = createService();
    prisma.allocation.findMany.mockResolvedValue([
      {
        id: "allocation-a",
        tenant: {
          email: "tenant@example.test",
          property: { notificationEmail: "property@example.test" },
        },
      },
    ]);

    await expect(service.sendMoveOutReminders()).resolves.toBe(1);
    expect(notificationQueue.add).toHaveBeenCalledWith(
      "move.out.reminder",
      {
        allocationId: "allocation-a",
        recipients: ["tenant@example.test", "property@example.test"],
      },
      expect.objectContaining({
        jobId: "move-out-reminder-allocation-a",
      }),
    );
  });

  it("allows the same stable row key to be imported for different properties", async () => {
    const { service, transaction, sheets } = createService();
    sheets.readRows.mockResolvedValue(sheetResult([headers, validRow]));

    await service.syncProperty(propertyA);
    await service.syncProperty({
      ...propertyA,
      id: "property-b",
    });

    const calls = transaction.intakeRequest.createManyAndReturn.mock.calls;
    expect(calls).toHaveLength(2);
    expect(calls[0][0].data[0]).toMatchObject({
      propertyId: "property-a",
      sheetRowKey: intakeRowKeyFor(validRow[0], validRow[4]),
    });
    expect(calls[1][0].data[0]).toMatchObject({
      propertyId: "property-b",
      sheetRowKey: intakeRowKeyFor(validRow[0], validRow[4]),
    });
    expect(calls[1][0].data[0].organizationId).toBe("org-a");
  });

  it("retains invalid rows with explicit missing-field and format errors", () => {
    const invalidRow = [
      "2026-03-01T10:00:00Z",
      "",
      "Sharma",
      "bad-phone",
      "not-an-email",
      "2026-04-01",
      "2026-05-01",
      "https://drive.google.com/file/d/id-proof/view",
      "",
    ];

    const [request] = validateSheetRows([headers, invalidRow]);

    expect(request.validationErrors).toEqual(
      expect.arrayContaining([
        "First name is required",
        "Email is invalid",
        "Phone is invalid",
      ]),
    );
    expect(request.rawData).toMatchObject({
      "First name": "",
      Email: "not-an-email",
      Phone: "bad-phone",
    });
  });

  it("requires exactly ten phone digits", () => {
    const invalidPhone = [...validRow];
    invalidPhone[3] = "+1 555 123 4567";
    const [request] = validateSheetRows([headers, invalidPhone]);
    expect(request.validationErrors).toContain("Phone is invalid");
  });

  it("matches trimmed case-insensitive aliases and ignores extra or DOB columns", () => {
    const aliasedHeaders = [
      " timestamp ",
      "FIRST NAME",
      "Last Name",
      "Phone",
      "Email",
      "Expected move-in date",
      " move-out date ",
      "Government Id (Ex : Adhar,PAN,Driving,License)",
      "Date of birth",
      "Age",
      "Notes",
    ];
    const aliasedRow = [
      validRow[0],
      validRow[1],
      validRow[2],
      validRow[3],
      validRow[4],
      validRow[5],
      validRow[6],
      validRow[7],
      "ignored-date-of-birth",
      "ignored-age",
      validRow[8],
    ];

    const [request] = validateSheetRows([aliasedHeaders, aliasedRow]);

    expect(request.validationErrors).toEqual([]);
    expect(request.rawData).toMatchObject({
      "Expected move-out date": validRow[6],
      "Government ID": validRow[7],
      Notes: validRow[8],
    });
    expect(request.rawData).not.toHaveProperty("Date of birth");
    expect(request.rawData).not.toHaveProperty("Age");
  });

  it("rejects a worksheet with missing required headers instead of silently importing nothing", async () => {
    const { service, sheets, property } = createService();
    sheets.readRows.mockResolvedValue(
      sheetResult([
        ["Timestamp", "First name", "Email"],
        ["2026-03-01", "Aanya", "aanya@example.test"],
      ]),
    );

    await expect(service.syncProperty(propertyA)).rejects.toMatchObject({
      response: expect.objectContaining({
        message: expect.stringContaining("Google Sheet validation failed"),
      }),
    });
    expect(property.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          intakeLastSyncError: expect.stringContaining(
            "Google Sheet validation failed",
          ),
        }),
      }),
    );
  });

  it("normalizes Google Sheets date serials and parses day-first and month-first dates", () => {
    const serialRow: unknown[] = [...validRow];
    serialRow[0] = 46082;
    serialRow[5] = 46082;
    serialRow[6] = 46112;
    const [request] = validateSheetRows([headers, serialRow]);

    expect(request.rawData.Timestamp).toBe("2026-03-01T00:00:00.000Z");
    expect(request.rawData["Expected move-out date"]).toBe(
      "2026-03-31T00:00:00.000Z",
    );
    expect(parseSheetDate("31/01/2026")?.toISOString()).toBe(
      "2026-01-31T00:00:00.000Z",
    );
    expect(parseSheetDate("01/31/2026")?.toISOString()).toBe(
      "2026-01-31T00:00:00.000Z",
    );
    expect(parseSheetDate("03/04/2026", "en_US")?.toISOString()).toBe(
      "2026-03-04T00:00:00.000Z",
    );
    expect(parseSheetDate("03/04/2026", "en_GB")?.toISOString()).toBe(
      "2026-04-03T00:00:00.000Z",
    );
  });

  it("keeps distinct invalid rows with missing timestamp or email distinguishable without row numbers", () => {
    const firstInvalid = [
      "",
      "Aanya",
      "Sharma",
      "+1 555 123 4567",
      "",
      "",
      "2026-04-01",
      "2026-05-01",
      "https://drive.google.com/file/d/id-proof/view",
      "",
    ];
    const secondInvalid = [
      "",
      "Riya",
      "Sharma",
      "+1 555 123 4567",
      "",
      "",
      "2026-04-01",
      "",
    ];

    const requests = validateSheetRows([headers, firstInvalid, secondInvalid]);

    expect(requests).toHaveLength(2);
    expect(requests[0].sheetRowKey).not.toBe(requests[1].sheetRowKey);
  });

  it("audits changes to a previously imported pending row", async () => {
    const updatedRow = [...validRow];
    updatedRow[8] = "Updated note";
    const currentRawData = Object.fromEntries(
      headers.map((header, index) => [header, validRow[index]]),
    );
    const { service, transaction, sheets } = createService();
    sheets.readRows.mockResolvedValue(sheetResult([headers, updatedRow]));
    transaction.intakeRequest.findMany.mockResolvedValue([
      {
        id: "intake-a",
        sheetRowKey: intakeRowKeyFor(validRow[0], validRow[4]),
        rawData: currentRawData,
        validationErrors: [],
      },
    ]);
    transaction.intakeRequest.updateMany.mockResolvedValue({ count: 1 });

    await expect(service.syncProperty(propertyA)).resolves.toBe(0);

    expect(transaction.intakeRequest.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          organizationId: "org-a",
          propertyId: "property-a",
          sheetRowKey: intakeRowKeyFor(validRow[0], validRow[4]),
        }),
        data: expect.objectContaining({
          rawData: expect.objectContaining({ Notes: "Updated note" }),
        }),
      }),
    );
    expect(transaction.auditEvent.createMany).toHaveBeenCalledWith(
      expect.objectContaining({
        data: [
          expect.objectContaining({
            action: "intake.updated",
            entityId: "intake-a",
          }),
        ],
      }),
    );
  });

  it("does not expose requests from an unassigned property to a manager", async () => {
    const managerContext = {
      ...context,
      userId: "manager-a",
      roleKey: "manager",
      propertyIds: ["property-a"],
    };
    const { service, prisma, transaction } = createService({
      contextValue: managerContext,
    });

    await expect(
      service.list("property-b", { page: 1, limit: 20 }, "manager-a"),
    ).rejects.toMatchObject({ status: 404 });
    expect(prisma.$transaction).not.toHaveBeenCalled();
    expect(transaction.intakeRequest.findMany).not.toHaveBeenCalled();
  });

  it("does not let a manager approve an intake request for an unassigned property", async () => {
    const managerContext = {
      ...context,
      userId: "manager-a",
      roleKey: "manager",
      propertyIds: ["property-a"],
    };
    const { service, prisma } = createService({
      contextValue: managerContext,
    });

    await expect(
      service.approve("property-b", "intake-b", "bed-b", "manager-a"),
    ).rejects.toMatchObject({ status: 404 });
    expect(prisma.$transaction).not.toHaveBeenCalled();
  });

  it("does not list enquiries from a property outside the manager scope", async () => {
    const managerContext = {
      ...context,
      userId: "manager-a",
      roleKey: "manager",
      propertyIds: ["property-a"],
    };
    const { service, prisma, transaction } = createService({
      contextValue: managerContext,
    });

    await expect(
      service.workspaceRecords(
        "property-b",
        {
          tab: IntakeWorkspaceTab.ENQUIRIES,
          page: 1,
          limit: 20,
        },
        "manager-a",
      ),
    ).rejects.toMatchObject({ status: 404 });
    expect(prisma.$transaction).not.toHaveBeenCalled();
    expect(transaction.lead).toBeUndefined();
  });

  it("converts an enquiry with an explicit bed and stores conversion lineage atomically", async () => {
    const transaction = {
      intakeRequest: {
        updateMany: jest.fn(),
        createManyAndReturn: jest.fn(),
        findMany: jest.fn(),
      },
      tenant: {
        create: jest.fn().mockResolvedValue({
          id: "tenant-a",
          firstName: "Aanya",
          lastName: "Sharma",
        }),
        findFirst: jest.fn().mockResolvedValue(null),
      },
      lead: {
        findFirst: jest.fn().mockResolvedValue({
          id: "lead-a",
          name: "Aanya Sharma",
          email: "aanya@example.test",
          phone: "+1 555 123 4567",
          status: LeadStatus.NEW,
          convertedTenantId: null,
        }),
        updateMany: jest.fn().mockResolvedValue({ count: 1 }),
      },
      auditEvent: { create: jest.fn(), createMany: jest.fn() },
    };
    const createForIntake = jest.fn().mockResolvedValue({ id: "allocation-a" });
    const { service } = createService({ transaction, createForIntake });

    await expect(
      service.convertLeadToTenant(
        "property-a",
        "lead-a",
        { bedId: "bed-a", moveInDate: "2026-04-01" },
        "owner-a",
      ),
    ).resolves.toMatchObject({
      tenant: { id: "tenant-a" },
      allocation: { id: "allocation-a" },
      alreadyConverted: false,
    });

    expect(transaction.tenant.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          organizationId: "org-a",
          propertyId: "property-a",
        }),
      }),
    );
    expect(createForIntake).toHaveBeenCalledWith(
      transaction,
      { tenantId: "tenant-a", bedId: "bed-a" },
      "owner-a",
      "property-a",
      new Date("2026-04-01"),
    );
    expect(transaction.lead.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          id: "lead-a",
          organizationId: "org-a",
          propertyId: "property-a",
        }),
        data: {
          status: LeadStatus.CONVERTED,
          convertedTenantId: "tenant-a",
        },
      }),
    );
    expect(transaction.auditEvent.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          action: "lead.converted",
          entityId: "lead-a",
          metadata: expect.objectContaining({ tenantId: "tenant-a" }),
        }),
      }),
    );
  });

  it("rejects duplicate tenant identity and does not create an allocation", async () => {
    const transaction = {
      intakeRequest: {
        updateMany: jest.fn(),
        createManyAndReturn: jest.fn(),
        findMany: jest.fn(),
      },
      tenant: {
        create: jest.fn(),
        findFirst: jest.fn().mockResolvedValue({ id: "existing-tenant" }),
      },
      lead: {
        findFirst: jest.fn().mockResolvedValue({
          id: "lead-a",
          name: "Aanya Sharma",
          email: "aanya@example.test",
          phone: "+1 555 123 4567",
          status: LeadStatus.NEW,
          convertedTenantId: null,
        }),
        updateMany: jest.fn(),
      },
      auditEvent: { create: jest.fn(), createMany: jest.fn() },
    };
    const createForIntake = jest.fn();
    const { service } = createService({ transaction, createForIntake });

    await expect(
      service.convertLeadToTenant(
        "property-a",
        "lead-a",
        { bedId: "bed-a", moveInDate: "2026-04-01" },
        "owner-a",
      ),
    ).rejects.toMatchObject({ status: 409 });
    expect(transaction.tenant.create).not.toHaveBeenCalled();
    expect(createForIntake).not.toHaveBeenCalled();
    expect(transaction.lead.updateMany).not.toHaveBeenCalled();
  });

  it("returns the linked tenant on a repeated conversion without allocating again", async () => {
    const transaction = {
      intakeRequest: {
        updateMany: jest.fn(),
        createManyAndReturn: jest.fn(),
        findMany: jest.fn(),
      },
      tenant: {
        create: jest.fn(),
        findFirst: jest.fn().mockResolvedValue({ id: "tenant-a" }),
      },
      lead: {
        findFirst: jest.fn().mockResolvedValue({
          id: "lead-a",
          name: "Aanya Sharma",
          email: "aanya@example.test",
          phone: "+1 555 123 4567",
          status: LeadStatus.CONVERTED,
          convertedTenantId: "tenant-a",
        }),
        updateMany: jest.fn(),
      },
      auditEvent: { create: jest.fn(), createMany: jest.fn() },
    };
    const createForIntake = jest.fn();
    const { service } = createService({ transaction, createForIntake });

    await expect(
      service.convertLeadToTenant(
        "property-a",
        "lead-a",
        { bedId: "bed-a", moveInDate: "2026-04-01" },
        "owner-a",
      ),
    ).resolves.toMatchObject({
      tenant: { id: "tenant-a" },
      allocation: null,
      alreadyConverted: true,
    });
    expect(transaction.tenant.create).not.toHaveBeenCalled();
    expect(createForIntake).not.toHaveBeenCalled();
    expect(transaction.lead.updateMany).not.toHaveBeenCalled();
  });

  it("does not approve or mark a request when its selected bed is no longer vacant", async () => {
    const request = {
      id: "intake-a",
      status: IntakeRequestStatus.PENDING,
      rawData: {
        Timestamp: validRow[0],
        "First name": validRow[1],
        "Last name": validRow[2],
        Phone: validRow[3],
        Email: validRow[4],
        "Expected move-in date": validRow[5],
        "Expected move-out date": validRow[6],
        "Government ID": validRow[7],
        Notes: validRow[8],
      },
      validationErrors: [],
    };
    const transaction = {
      intakeRequest: {
        findFirst: jest.fn().mockResolvedValue(request),
        updateMany: jest.fn(),
        createManyAndReturn: jest.fn(),
        findMany: jest.fn(),
      },
      tenant: {
        create: jest.fn().mockResolvedValue({ id: "tenant-a" }),
        findFirst: jest.fn().mockResolvedValue(null),
      },
      auditEvent: { create: jest.fn(), createMany: jest.fn() },
    };
    const createForIntake = jest
      .fn()
      .mockRejectedValue({ status: 409, message: "Bed is occupied" });
    const { service } = createService({ transaction, createForIntake });

    await expect(
      service.approve("property-a", "intake-a", "bed-a", "owner-a"),
    ).rejects.toMatchObject({ status: 409 });
    expect(createForIntake).toHaveBeenCalled();
    expect(transaction.intakeRequest.updateMany).not.toHaveBeenCalled();
    expect(transaction.auditEvent.create).not.toHaveBeenCalled();
  });

  it("queues an approval email after the intake transaction commits when SMTP is configured", async () => {
    const request = {
      id: "intake-a",
      status: IntakeRequestStatus.PENDING,
      rawData: Object.fromEntries(
        headers.map((header, index) => [header, validRow[index]]),
      ),
      validationErrors: [],
    };
    const transaction: IntakeTransaction = {
      intakeRequest: {
        findFirst: jest.fn().mockResolvedValue(request),
        updateMany: jest.fn().mockResolvedValue({ count: 1 }),
        createManyAndReturn: jest.fn(),
        findMany: jest.fn(),
      },
      tenant: {
        create: jest.fn().mockResolvedValue({
          id: "tenant-a",
          email: "aanya@example.test",
        }),
        findFirst: jest.fn().mockResolvedValue(null),
      },
      auditEvent: {
        create: jest.fn().mockResolvedValue({}),
        createMany: jest.fn(),
      },
    };
    const { service, notificationQueue } = createService({
      transaction,
      emailConfigured: true,
    });

    await expect(
      service.approve("property-a", "intake-a", "bed-a", "owner-a"),
    ).resolves.toMatchObject({ notificationQueued: true });

    expect(notificationQueue.add).toHaveBeenCalledWith(
      "intake.approved",
      { to: "aanya@example.test" },
      expect.objectContaining({ attempts: 3 }),
    );
    expect(transaction.intakeRequest.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          status: IntakeRequestStatus.APPROVED,
          tenantId: "tenant-a",
        }),
      }),
    );
  });

  it("keeps intake approval successful when notification enqueue throws", async () => {
    const request = {
      id: "intake-a",
      status: IntakeRequestStatus.PENDING,
      rawData: Object.fromEntries(
        headers.map((header, index) => [header, validRow[index]]),
      ),
      validationErrors: [],
    };
    const transaction: IntakeTransaction = {
      intakeRequest: {
        findFirst: jest.fn().mockResolvedValue(request),
        updateMany: jest.fn().mockResolvedValue({ count: 1 }),
        createManyAndReturn: jest.fn(),
        findMany: jest.fn(),
      },
      tenant: {
        create: jest.fn().mockResolvedValue({
          id: "tenant-a",
          email: "aanya@example.test",
        }),
        findFirst: jest.fn().mockResolvedValue(null),
      },
      auditEvent: {
        create: jest.fn().mockResolvedValue({}),
        createMany: jest.fn(),
      },
    };
    const notifications = {
      enqueue: jest.fn().mockRejectedValue(new Error("queue unavailable")),
    };
    const { service } = createService({
      transaction,
      notifications,
      emailConfigured: false,
    });

    await expect(
      service.approve("property-a", "intake-a", "bed-a", "owner-a"),
    ).resolves.toMatchObject({
      tenant: { id: "tenant-a" },
      allocation: { id: "allocation-a" },
    });
  });

  it("queues a rejection email including the required reason when SMTP is configured", async () => {
    const request = {
      id: "intake-a",
      rawData: Object.fromEntries(
        headers.map((header, index) => [header, validRow[index]]),
      ),
    };
    const transaction: IntakeTransaction = {
      intakeRequest: {
        updateMany: jest.fn().mockResolvedValue({ count: 1 }),
        findFirstOrThrow: jest.fn().mockResolvedValue(request),
        createManyAndReturn: jest.fn(),
        findMany: jest.fn(),
      },
      tenant: { create: jest.fn() },
      auditEvent: {
        create: jest.fn().mockResolvedValue({}),
        createMany: jest.fn(),
      },
    };
    const { service, notificationQueue } = createService({
      transaction,
      emailConfigured: true,
    });

    await expect(
      service.reject("property-a", "intake-a", "Missing details", "owner-a"),
    ).resolves.toMatchObject({ notificationQueued: true });

    expect(notificationQueue.add).toHaveBeenCalledWith(
      "intake.rejected",
      { to: "aanya@example.test", reason: "Missing details" },
      expect.objectContaining({ attempts: 3 }),
    );
  });
});
