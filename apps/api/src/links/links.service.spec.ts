import { HttpStatus } from '@nestjs/common';
import { LinkType } from '../prisma/generated-prisma';
import { PolicyService } from '../authorization/policy.service';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService, TenantContextValue } from '../tenant/tenant-context.service';
import { CreateLinkDto, LinkListQueryDto } from './dto/links.dto';
import { LinksService } from './links.service';

describe('LinksService', () => {
  const owner: TenantContextValue = {
    userId: 'owner-a',
    membershipId: 'membership-a',
    roleId: 'role-owner',
    organizationId: 'org-a',
    roleKey: 'owner_admin',
    propertyIds: [],
  };

  function createService(
    context: TenantContextValue = owner,
    prismaOverrides: Record<string, unknown> = {},
    can = jest.fn().mockResolvedValue(true),
  ) {
    const link = {
      count: jest.fn().mockResolvedValue(0),
      findMany: jest.fn().mockResolvedValue([]),
      findFirst: jest.fn().mockResolvedValue(null),
      create: jest.fn(),
      updateMany: jest.fn(),
      deleteMany: jest.fn(),
      groupBy: jest.fn().mockResolvedValue([]),
    };
    const linkCategory = {
      findFirst: jest.fn().mockResolvedValue(null),
      findMany: jest.fn().mockResolvedValue([]),
      create: jest.fn(),
      updateMany: jest.fn(),
      deleteMany: jest.fn(),
    };
    const property = {
      findFirst: jest.fn().mockResolvedValue({ id: 'property-a' }),
    };
    const prisma = {
      ...prismaOverrides,
      link,
      linkCategory,
      property,
    } as unknown as PrismaService;
    const service = new LinksService(
      prisma,
      { current: () => context } as unknown as TenantContextService,
      { can } as unknown as PolicyService,
    );
    return { service, link, linkCategory, property, can };
  }

  it('scopes manager link queries to assigned properties and organization links', async () => {
    const manager: TenantContextValue = {
      ...owner,
      userId: 'manager-a',
      roleKey: 'manager',
      propertyIds: ['property-a'],
    };
    const { service, link } = createService(manager);

    await service.list('manager-a', new LinkListQueryDto());

    expect(link.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: {
          organizationId: 'org-a',
          AND: [
            {
              OR: [
                { propertyId: null },
                { propertyId: { in: ['property-a'] } },
              ],
            },
          ],
        },
      }),
    );
  });

  it('hides links for properties outside the manager assignment', async () => {
    const manager: TenantContextValue = {
      ...owner,
      userId: 'manager-a',
      roleKey: 'manager',
      propertyIds: ['property-a'],
    };
    const can = jest
      .fn()
      .mockResolvedValueOnce(true)
      .mockResolvedValueOnce(false);
    const { service, link } = createService(manager, {}, can);

    await expect(
      service.list(
        'manager-a',
        Object.assign(new LinkListQueryDto(), { propertyId: 'property-b' }),
      ),
    ).rejects.toMatchObject({ status: HttpStatus.NOT_FOUND });
    expect(link.findMany).not.toHaveBeenCalled();
  });

  it('includes the organization filter when requesting a property-scoped list', async () => {
    const { service, link } = createService();
    await service.list(
      owner.userId,
      Object.assign(new LinkListQueryDto(), { propertyId: 'property-a' }),
    );

    expect(link.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: {
          organizationId: 'org-a',
          AND: [
            {
              OR: [
                { propertyId: 'property-a' },
                { propertyId: null },
              ],
            },
          ],
        },
      }),
    );
  });

  it('does not allow managers to create organization-wide links', async () => {
    const manager: TenantContextValue = {
      ...owner,
      userId: 'manager-a',
      roleKey: 'manager',
      propertyIds: ['property-a'],
    };
    const { service } = createService(manager);

    await expect(
      service.create(
        'manager-a',
        Object.assign(new CreateLinkDto(), {
          title: 'Help',
          type: LinkType.URL,
          url: 'https://example.com/help',
        }),
      ),
    ).rejects.toMatchObject({ status: HttpStatus.NOT_FOUND });
  });

  it('audits a link creation in the same transaction without storing its URL', async () => {
    const created = {
      id: 'link-a',
      propertyId: 'property-a',
      categoryId: null,
      title: 'Help',
      type: LinkType.URL,
      url: 'https://example.com/help',
      description: null,
      isFavourite: false,
      createdAt: new Date(),
      updatedAt: new Date(),
      property: { id: 'property-a', name: 'North House' },
      category: null,
    };
    const linkCreate = jest.fn().mockResolvedValue(created);
    const auditCreate = jest.fn().mockResolvedValue({});
    const transaction = {
      link: { create: linkCreate },
      auditEvent: { create: auditCreate },
    };
    const prisma = {
      property: {
        findFirst: jest.fn().mockResolvedValue({ id: 'property-a' }),
      },
      linkCategory: { findFirst: jest.fn().mockResolvedValue(null) },
      $transaction: jest.fn(
        (operation: (tx: typeof transaction) => Promise<unknown>) =>
          operation(transaction),
      ),
    } as unknown as PrismaService;
    const { service } = createService(
      owner,
      prisma as unknown as Record<string, unknown>,
    );

    await expect(
      service.create(
        owner.userId,
        Object.assign(new CreateLinkDto(), {
          title: 'Help',
          type: LinkType.URL,
          url: 'https://example.com/help?token=private',
          propertyId: 'property-a',
        }),
      ),
    ).resolves.toEqual(created);
    expect(auditCreate).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          action: 'link.created',
          entityId: 'link-a',
          metadata: { type: LinkType.URL, categoryId: null },
        }),
      }),
    );
    expect(JSON.stringify(auditCreate.mock.calls)).not.toContain('private');
  });
});
