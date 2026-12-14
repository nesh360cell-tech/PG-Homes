import {
  runWithAuditRequestIp,
  withAuditRequestIp,
} from './audit-request-ip';

describe('audit request IP metadata', () => {
  it('adds the trusted request IP to audit writes in transactions', async () => {
    const transaction = {
      auditEvent: {
        create: jest.fn().mockResolvedValue({ id: 'event-a' }),
        createMany: jest.fn().mockResolvedValue({ count: 1 }),
      },
    };
    const client = withAuditRequestIp({
      auditEvent: {
        create: jest.fn().mockResolvedValue({ id: 'root-event' }),
      },
      $transaction: jest.fn(
        async (callback: (tx: typeof transaction) => Promise<unknown>) =>
          callback(transaction),
      ),
    });

    await runWithAuditRequestIp('203.0.113.8', async () => {
      await client.$transaction(async (tx) => {
        await tx.auditEvent.create({
          data: { action: 'tenant.created', metadata: { origin: 'api' } },
        });
        await tx.auditEvent.createMany({
          data: [{ action: 'tenant.updated' }, { action: 'staff.invited' }],
        });
      });
    });

    expect(transaction.auditEvent.create).toHaveBeenCalledWith({
      data: {
        action: 'tenant.created',
        metadata: { origin: 'api', ip: '203.0.113.8' },
      },
    });
    expect(transaction.auditEvent.createMany).toHaveBeenCalledWith({
      data: [
        { action: 'tenant.updated', metadata: { ip: '203.0.113.8' } },
        { action: 'staff.invited', metadata: { ip: '203.0.113.8' } },
      ],
    });
  });

  it('leaves event payloads unchanged outside an HTTP request context', async () => {
    const create = jest.fn().mockResolvedValue({ id: 'event-a' });
    const client = withAuditRequestIp({
      auditEvent: { create },
    });

    await client.auditEvent.create({
      data: { action: 'tenant.created', metadata: { origin: 'job' } },
    });

    expect(create).toHaveBeenCalledWith({
      data: { action: 'tenant.created', metadata: { origin: 'job' } },
    });
  });
});
