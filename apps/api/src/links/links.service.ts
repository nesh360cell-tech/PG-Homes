import { HttpStatus, Injectable } from '@nestjs/common';
import { Prisma } from '../prisma/generated-prisma';
import { LinkType } from '../prisma/generated-prisma';
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';
import { Page, paginate } from '../common/pagination';
import { PolicyService } from '../authorization/policy.service';
import { PrismaService } from '../prisma/prisma.service';
import { TenantContextService, TenantContextValue } from '../tenant/tenant-context.service';
import {
  CreateLinkDto,
  LinkCategoryDto,
  LinkListQueryDto,
  UpdateLinkDto,
} from './dto/links.dto';

@Injectable()
export class LinksService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
    private readonly policy: PolicyService,
  ) {}

  async list(actorUserId: string, query: LinkListQueryDto): Promise<Page<unknown>> {
    const context = await this.requireRead(actorUserId);
    const where = await this.buildWhere(context, query);
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.link.findMany({
          where,
          select: {
            id: true,
            propertyId: true,
            categoryId: true,
            title: true,
            type: true,
            url: true,
            description: true,
            isFavourite: true,
            createdAt: true,
            updatedAt: true,
            property: { select: { id: true, name: true } },
            category: { select: { id: true, name: true } },
          },
          orderBy: [{ isFavourite: 'desc' }, { createdAt: 'desc' }, { id: 'asc' }],
          skip,
          take,
        }),
      () => this.prisma.link.count({ where }),
    );
  }

  async summary(actorUserId: string, query: LinkListQueryDto) {
    const context = await this.requireRead(actorUserId);
    const where = await this.buildWhere(context, { propertyId: query.propertyId });
    const [total, grouped] = await Promise.all([
      this.prisma.link.count({ where }),
      this.prisma.link.groupBy({
        by: ['type'],
        where,
        _count: { _all: true },
      }),
    ]);
    const counts = new Map(
      grouped.map(({ type, _count }) => [type, _count._all]),
    );
    return {
      total,
      forms: counts.get(LinkType.FORM) ?? 0,
      sheets: counts.get(LinkType.SHEET) ?? 0,
      documents: counts.get(LinkType.DOCUMENT) ?? 0,
      urls: counts.get(LinkType.URL) ?? 0,
    };
  }

  async categories(actorUserId: string) {
    const context = await this.requireRead(actorUserId);
    const data = await this.prisma.linkCategory.findMany({
      where: { organizationId: context.organizationId },
      select: {
        id: true,
        name: true,
        _count: {
          select: {
            links: { where: this.accessibleScope(context) },
          },
        },
      },
      orderBy: { name: 'asc' },
    });
    return { data };
  }

  async create(
    actorUserId: string,
    input: CreateLinkDto,
  ) {
    const context = await this.requireRead(actorUserId);
    await this.requireManageProperty(actorUserId, context, input.propertyId);
    await this.requireCategory(context, input.categoryId);

    return this.prisma.$transaction(async (transaction) => {
      const link = await transaction.link.create({
        data: {
          organizationId: context.organizationId,
          propertyId: input.propertyId ?? null,
          categoryId: input.categoryId ?? null,
          title: input.title,
          type: input.type,
          url: input.url,
          description: input.description ?? null,
          isFavourite: input.isFavourite ?? false,
        },
        select: {
          id: true,
          propertyId: true,
          categoryId: true,
          title: true,
          type: true,
          url: true,
          description: true,
          isFavourite: true,
          createdAt: true,
          updatedAt: true,
          property: { select: { id: true, name: true } },
          category: { select: { id: true, name: true } },
        },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId: link.propertyId,
          actorUserId,
          action: 'link.created',
          entityType: 'Link',
          entityId: link.id,
          metadata: {
            type: link.type,
            categoryId: link.categoryId,
          },
        },
      });
      return link;
    });
  }

  async update(actorUserId: string, linkId: string, input: UpdateLinkDto) {
    const context = await this.requireRead(actorUserId);
    const current = await this.findAccessibleLink(context, linkId);
    await this.requireManageProperty(actorUserId, context, current.propertyId);
    const propertyId =
      input.propertyId === undefined ? current.propertyId : input.propertyId;
    const categoryId =
      input.categoryId === undefined ? current.categoryId : input.categoryId;
    await this.requireManageProperty(actorUserId, context, propertyId);
    await this.requireCategory(context, categoryId);

    const data: Prisma.LinkUpdateManyMutationInput = {
      ...(input.title !== undefined ? { title: input.title } : {}),
      ...(input.type !== undefined ? { type: input.type } : {}),
      ...(input.url !== undefined ? { url: input.url } : {}),
      ...(input.description !== undefined
        ? { description: input.description }
        : {}),
      ...(input.isFavourite !== undefined
        ? { isFavourite: input.isFavourite }
        : {}),
      ...(input.propertyId !== undefined ? { propertyId } : {}),
      ...(input.categoryId !== undefined ? { categoryId } : {}),
    };
    if (Object.keys(data).length === 0) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        'At least one link field must be provided',
      );
    }

    return this.prisma.$transaction(async (transaction) => {
      const result = await transaction.link.updateMany({
        where: { id: linkId, organizationId: context.organizationId },
        data,
      });
      if (result.count !== 1) throw this.notFound();
      const updated = await transaction.link.findFirstOrThrow({
        where: { id: linkId, organizationId: context.organizationId },
        select: {
          id: true,
          propertyId: true,
          categoryId: true,
          title: true,
          type: true,
          url: true,
          description: true,
          isFavourite: true,
          createdAt: true,
          updatedAt: true,
          property: { select: { id: true, name: true } },
          category: { select: { id: true, name: true } },
        },
      });
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId: updated.propertyId ?? current.propertyId,
          actorUserId,
          action: 'link.updated',
          entityType: 'Link',
          entityId: linkId,
          metadata: { changedFields: Object.keys(data) },
        },
      });
      return updated;
    });
  }

  async remove(actorUserId: string, linkId: string) {
    const context = await this.requireRead(actorUserId);
    const current = await this.findAccessibleLink(context, linkId);
    await this.requireManageProperty(actorUserId, context, current.propertyId);

    await this.prisma.$transaction(async (transaction) => {
      const result = await transaction.link.deleteMany({
        where: { id: linkId, organizationId: context.organizationId },
      });
      if (result.count !== 1) throw this.notFound();
      await transaction.auditEvent.create({
        data: {
          organizationId: context.organizationId,
          propertyId: current.propertyId,
          actorUserId,
          action: 'link.deleted',
          entityType: 'Link',
          entityId: linkId,
          metadata: { type: current.type, categoryId: current.categoryId },
        },
      });
    });
    return { id: linkId, deleted: true };
  }

  async createCategory(actorUserId: string, input: LinkCategoryDto) {
    const context = await this.requireCategoryManager(actorUserId);
    try {
      return await this.prisma.$transaction(async (transaction) => {
        const category = await transaction.linkCategory.create({
          data: {
            organizationId: context.organizationId,
            name: input.name,
          },
          select: { id: true, name: true, createdAt: true },
        });
        await transaction.auditEvent.create({
          data: {
            organizationId: context.organizationId,
            actorUserId,
            action: 'link_category.created',
            entityType: 'LinkCategory',
            entityId: category.id,
            metadata: { name: category.name },
          },
        });
        return category;
      });
    } catch (error) {
      this.throwDuplicate(error);
      throw error;
    }
  }

  async updateCategory(
    actorUserId: string,
    categoryId: string,
    input: LinkCategoryDto,
  ) {
    const context = await this.requireCategoryManager(actorUserId);
    const current = await this.prisma.linkCategory.findFirst({
      where: { id: categoryId, organizationId: context.organizationId },
    });
    if (!current) throw this.notFound();
    try {
      return await this.prisma.$transaction(async (transaction) => {
        const result = await transaction.linkCategory.updateMany({
          where: { id: categoryId, organizationId: context.organizationId },
          data: { name: input.name },
        });
        if (result.count !== 1) throw this.notFound();
        const category = await transaction.linkCategory.findFirstOrThrow({
          where: { id: categoryId, organizationId: context.organizationId },
          select: { id: true, name: true, createdAt: true },
        });
        await transaction.auditEvent.create({
          data: {
            organizationId: context.organizationId,
            actorUserId,
            action: 'link_category.updated',
            entityType: 'LinkCategory',
            entityId: categoryId,
            metadata: { changedFields: ['name'] },
          },
        });
        return category;
      });
    } catch (error) {
      this.throwDuplicate(error);
      throw error;
    }
  }

  async removeCategory(actorUserId: string, categoryId: string) {
    const context = await this.requireCategoryManager(actorUserId);
    const category = await this.prisma.linkCategory.findFirst({
      where: { id: categoryId, organizationId: context.organizationId },
      select: {
        id: true,
        name: true,
        _count: { select: { links: true } },
      },
    });
    if (!category) throw this.notFound();
    if (category._count.links > 0) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.RESOURCE_IN_USE,
        'A category with links cannot be deleted. Reassign or delete its links first.',
      );
    }

    try {
      await this.prisma.$transaction(async (transaction) => {
        const result = await transaction.linkCategory.deleteMany({
          where: { id: categoryId, organizationId: context.organizationId },
        });
        if (result.count !== 1) throw this.notFound();
        await transaction.auditEvent.create({
          data: {
            organizationId: context.organizationId,
            actorUserId,
            action: 'link_category.deleted',
            entityType: 'LinkCategory',
            entityId: categoryId,
            metadata: { name: category.name },
          },
        });
      });
    } catch (error) {
      if (
        error instanceof Prisma.PrismaClientKnownRequestError &&
        error.code === 'P2003'
      ) {
        throw new AppException(
          HttpStatus.CONFLICT,
          AppErrorCode.RESOURCE_IN_USE,
          'A category with links cannot be deleted. Reassign or delete its links first.',
        );
      }
      throw error;
    }
    return { id: categoryId, deleted: true };
  }

  private async buildWhere(
    context: TenantContextValue,
    query: Partial<LinkListQueryDto>,
  ): Promise<Prisma.LinkWhereInput> {
    if (
      query.propertyId &&
      !(await this.policy.can(
        context.userId,
        'property.read',
        { propertyId: query.propertyId, tenantContext: context },
      ))
    ) {
      throw this.notFound();
    }
    if (
      query.categoryId &&
      !(await this.prisma.linkCategory.findFirst({
        where: {
          id: query.categoryId,
          organizationId: context.organizationId,
        },
        select: { id: true },
      }))
    ) {
      throw this.notFound();
    }

    const search = query.search?.trim();
    const conditions: Prisma.LinkWhereInput[] = [];
    if (context.roleKey !== 'owner_admin') {
      conditions.push({
        OR: [
          { propertyId: null },
          { propertyId: { in: context.propertyIds } },
        ],
      });
    }
    if (query.propertyId) {
      conditions.push({
        OR: [
          { propertyId: query.propertyId },
          { propertyId: null },
        ],
      });
    }
    if (search) {
      conditions.push({
        OR: [
          { title: { contains: search, mode: 'insensitive' } },
          { description: { contains: search, mode: 'insensitive' } },
        ],
      });
    }
    return {
      organizationId: context.organizationId,
      ...(query.categoryId ? { categoryId: query.categoryId } : {}),
      ...(query.type ? { type: query.type } : {}),
      ...(query.isFavourite !== undefined
        ? { isFavourite: query.isFavourite }
        : {}),
      ...(conditions.length > 0 ? { AND: conditions } : {}),
    };
  }

  private accessibleScope(
    context: TenantContextValue,
  ): Prisma.LinkWhereInput {
    return {
      organizationId: context.organizationId,
      ...(context.roleKey === 'owner_admin'
        ? {}
        : {
            OR: [
              { propertyId: null },
              { propertyId: { in: context.propertyIds } },
            ],
          }),
    };
  }

  private async requireRead(actorUserId: string) {
    const context = this.tenantContext.current();
    if (!context || context.userId !== actorUserId) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.FORBIDDEN,
        'An organization session is required',
      );
    }
    if (
      !(await this.policy.can(actorUserId, 'property.read', {
        tenantContext: context,
      }))
    ) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.FORBIDDEN,
        'Permission denied',
      );
    }
    return context;
  }

  private async requireManageProperty(
    actorUserId: string,
    context: TenantContextValue,
    propertyId: string | null | undefined,
  ) {
    if (!propertyId) {
      if (
        context.roleKey !== 'owner_admin' ||
        !(await this.policy.can(actorUserId, 'property.manage', {
          tenantContext: context,
        }))
      ) {
        throw this.notFound();
      }
      return;
    }
    if (
      !(await this.policy.can(actorUserId, 'property.manage', {
        propertyId,
        tenantContext: context,
      }))
    ) {
      throw this.notFound();
    }
    const property = await this.prisma.property.findFirst({
      where: { id: propertyId, organizationId: context.organizationId },
      select: { id: true },
    });
    if (!property) throw this.notFound();
  }

  private async requireCategory(
    context: TenantContextValue,
    categoryId: string | null | undefined,
  ) {
    if (!categoryId) return;
    const category = await this.prisma.linkCategory.findFirst({
      where: { id: categoryId, organizationId: context.organizationId },
      select: { id: true },
    });
    if (!category) throw this.notFound();
  }

  private async requireCategoryManager(actorUserId: string) {
    const context = await this.requireRead(actorUserId);
    if (
      context.roleKey !== 'owner_admin' ||
      !(await this.policy.can(actorUserId, 'property.manage', {
        tenantContext: context,
      }))
    ) {
      throw this.notFound();
    }
    return context;
  }

  private async findAccessibleLink(
    context: TenantContextValue,
    linkId: string,
  ) {
    const scope: Prisma.LinkWhereInput =
      context.roleKey === 'owner_admin'
        ? { organizationId: context.organizationId }
        : {
            organizationId: context.organizationId,
            OR: [
              { propertyId: null },
              { propertyId: { in: context.propertyIds } },
            ],
          };
    const link = await this.prisma.link.findFirst({
      where: { AND: [scope, { id: linkId }] },
      select: {
        id: true,
        propertyId: true,
        categoryId: true,
        type: true,
      },
    });
    if (!link) throw this.notFound();
    return link;
  }

  private throwDuplicate(error: unknown): void {
    if (
      error instanceof Prisma.PrismaClientKnownRequestError &&
      error.code === 'P2002'
    ) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.DUPLICATE_RESOURCE,
        'A category with this name already exists',
      );
    }
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      'Resource not found',
    );
  }
}
