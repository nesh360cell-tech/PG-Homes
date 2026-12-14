import { scopeTenantQueryArgs } from './tenant-prisma.service';

describe('tenant Prisma query scoping', () => {
  it('constrains reads to the authenticated organization even when another org ID is requested', () => {
    const args = scopeTenantQueryArgs(
      'Tenant',
      'findMany',
      { where: { organizationId: 'org-b', id: 'tenant-b' } },
      'org-a',
    );

    expect(args.where).toEqual({
      AND: [
        { organizationId: 'org-a' },
        { organizationId: 'org-b', id: 'tenant-b' },
      ],
    });

    const rows = [
      { id: 'tenant-a', organizationId: 'org-a' },
      { id: 'tenant-b', organizationId: 'org-b' },
    ];
    const conditions = args.where?.AND as Array<Record<string, string>>;
    const scopedRows = rows.filter((row) =>
      conditions.every((condition) =>
        Object.entries(condition).every(
          ([field, value]) => row[field as keyof typeof row] === value,
        ),
      ),
    );
    expect(scopedRows).toEqual([]);
  });

  it('forces the session organization on creates and updates', () => {
    const create = scopeTenantQueryArgs(
      'Tenant',
      'create',
      { data: { organizationId: 'org-b', firstName: 'A' } },
      'org-a',
    );
    const update = scopeTenantQueryArgs(
      'Tenant',
      'update',
      {
        where: { id: 'tenant-b' },
        data: { organizationId: 'org-b', lastName: 'B' },
      },
      'org-a',
    );

    expect(create.data).toMatchObject({ organizationId: 'org-a' });
    expect(update.where?.AND).toEqual([
      { organizationId: 'org-a' },
      { id: 'tenant-b' },
    ]);
    expect(update.data).toMatchObject({ organizationId: 'org-a' });
  });

  it('scopes payment records to the session organization', () => {
    const create = scopeTenantQueryArgs(
      'PaymentOrder',
      'create',
      {
        data: {
          organizationId: 'org-b',
          invoiceId: 'invoice-b',
          amountPaise: 10000n,
        },
      },
      'org-a',
    );
    const read = scopeTenantQueryArgs(
      'LedgerEntry',
      'findMany',
      { where: { organizationId: 'org-b' } },
      'org-a',
    );

    expect(create.data).toMatchObject({ organizationId: 'org-a' });
    expect(read.where?.AND).toEqual([
      { organizationId: 'org-a' },
      { organizationId: 'org-b' },
    ]);
  });
});
