import { createHash, randomBytes } from 'node:crypto';
import * as argon2 from 'argon2';
import {
  HttpStatus,
  Injectable,
} from '@nestjs/common';
import { Prisma } from "../prisma/generated-prisma";
import { AppErrorCode } from '../common/app-error-codes';
import { AppException } from '../common/app-exception';
import { Page, paginate } from '../common/pagination';
import { EmailVerificationService } from '../auth/email-verification.service';
import { PrismaService } from '../prisma/prisma.service';
import { RedisService } from '../redis/redis.service';
import { TenantContextService, TenantContextValue } from '../tenant/tenant-context.service';
import { PolicyService } from '../authorization/policy.service';
import {
  PERMISSION_CATALOG,
  PermissionKey,
} from '../authorization/permission-catalog';
import {
  AcceptStaffInvitationDto,
  CreateStaffRoleDto,
  InviteStaffDto,
  StaffListQueryDto,
  UpdateStaffRoleDto,
  UpdateStaffMembershipDto,
} from './dto/staff.dto';

const INVITATION_TTL_SECONDS = 24 * 60 * 60;
const STAFF_ROLES_EXCLUDED_FROM_INVITATIONS = [
  'super_admin',
  'public',
  'resident',
];
const RESERVED_ROLE_KEYS = new Set([
  'owner_admin',
  'manager',
  'finance',
  'ops',
  ...STAFF_ROLES_EXCLUDED_FROM_INVITATIONS,
]);

interface StaffInvitation {
  organizationId: string;
  invitedByUserId: string;
  email: string;
  name: string;
  roleId: string;
  propertyIds: string[];
  existingUserId: string | null;
}

@Injectable()
export class StaffService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly redis: RedisService,
    private readonly email: EmailVerificationService,
    private readonly tenantContext: TenantContextService,
    private readonly policy: PolicyService,
  ) {}

  async list(query: StaffListQueryDto): Promise<Page<unknown>> {
    const tenant = this.requireTenant();
    const where: Prisma.UserMembershipWhereInput = {
      organizationId: tenant.organizationId,
      ...(query.status === 'ALL'
        ? {}
        : { isActive: query.status !== 'INACTIVE' }),
      role: {
        is: { key: { notIn: STAFF_ROLES_EXCLUDED_FROM_INVITATIONS } },
      },
      ...(query.propertyId
        ? { assignments: { some: { propertyId: query.propertyId } } }
        : {}),
    };

    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.userMembership.findMany({
          where,
          skip,
          take,
          orderBy: { createdAt: 'desc' },
          select: {
            id: true,
            isActive: true,
            role: { select: { id: true, key: true, name: true } },
            user: {
              select: {
                id: true,
                email: true,
                name: true,
                phone: true,
                isActive: true,
              },
            },
            assignments: {
              select: {
                propertyId: true,
                property: { select: { name: true } },
              },
            },
          },
        }),
      () => this.prisma.userMembership.count({ where }),
    );
  }

  async listAssignableRoles(actorUserId: string) {
    const tenant = this.requireTenant();
    if (
      !(await this.policy.can(actorUserId, 'role.grant', {
        tenantContext: tenant,
      }))
    ) {
      throw this.notFound();
    }
    const data = await this.prisma.role.findMany({
      where: {
        OR: [{ organizationId: null }, { organizationId: tenant.organizationId }],
        key: { notIn: STAFF_ROLES_EXCLUDED_FROM_INVITATIONS },
      },
      select: {
        id: true,
        key: true,
        name: true,
        isSystem: true,
        permissions: {
          select: { permission: { select: { key: true } } },
        },
      },
      orderBy: { name: 'asc' },
    });
    return { data };
  }

  async listPermissions() {
    const data = await this.prisma.permission.findMany({
      where: { key: { in: [...PERMISSION_CATALOG] } },
      select: { key: true, description: true },
      orderBy: { key: 'asc' },
    });
    return { data };
  }

  async createRole(input: CreateStaffRoleDto, actorUserId: string) {
    const tenant = this.requireTenant();
    const key = this.roleKey(input.name);
    if (RESERVED_ROLE_KEYS.has(key)) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.DUPLICATE_RESOURCE,
        'This role name is reserved',
      );
    }
    await this.assertGrantPermissions(
      actorUserId,
      tenant,
      input.permissions,
    );
    const permissions = await this.findPermissionRows(input.permissions);

    try {
      return await this.prisma.$transaction(async (transaction) => {
        const role = await transaction.role.create({
          data: {
            organizationId: tenant.organizationId,
            key,
            name: input.name.trim(),
            isSystem: false,
          },
          select: { id: true },
        });
        if (permissions.length > 0) {
          await transaction.rolePermission.createMany({
            data: permissions.map((permission) => ({
              organizationId: tenant.organizationId,
              roleId: role.id,
              permissionId: permission.id,
            })),
          });
        }
        return transaction.role.findFirstOrThrow({
          where: { id: role.id, organizationId: tenant.organizationId },
          select: this.roleResponseSelect(),
        });
      });
    } catch (error) {
      if (
        error instanceof Prisma.PrismaClientKnownRequestError &&
        error.code === 'P2002'
      ) {
        throw new AppException(
          HttpStatus.CONFLICT,
          AppErrorCode.DUPLICATE_RESOURCE,
          'A role with this name already exists',
        );
      }
      throw error;
    }
  }

  async updateRole(
    roleId: string,
    input: UpdateStaffRoleDto,
    actorUserId: string,
  ) {
    if (input.name === undefined && input.permissions === undefined) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        'A role name or permission change is required',
      );
    }
    const tenant = this.requireTenant();
    const current = await this.prisma.role.findFirst({
      where: {
        id: roleId,
        organizationId: tenant.organizationId,
        isSystem: false,
      },
      select: {
        id: true,
        permissions: {
          select: { permission: { select: { key: true } } },
        },
      },
    });
    if (!current) throw this.notFound();

    const permissions =
      input.permissions === undefined
        ? undefined
        : await this.findPermissionRows(input.permissions);
    if (input.permissions !== undefined) {
      const currentKeys = new Set(
        current.permissions.map(({ permission }) => permission.key),
      );
      const newGrants = input.permissions.filter(
        (permission) => !currentKeys.has(permission),
      );
      await this.assertGrantPermissions(actorUserId, tenant, newGrants);
    }

    return this.prisma.$transaction(async (transaction) => {
      const updated = await transaction.role.updateMany({
        where: {
          id: roleId,
          organizationId: tenant.organizationId,
          isSystem: false,
        },
        data: input.name === undefined ? {} : { name: input.name.trim() },
      });
      if (updated.count !== 1) throw this.notFound();

      if (permissions !== undefined) {
        await transaction.rolePermission.deleteMany({
          where: { organizationId: tenant.organizationId, roleId },
        });
        if (permissions.length > 0) {
          await transaction.rolePermission.createMany({
            data: permissions.map((permission) => ({
              organizationId: tenant.organizationId,
              roleId,
              permissionId: permission.id,
            })),
          });
        }
      }
      return transaction.role.findFirstOrThrow({
        where: { id: roleId, organizationId: tenant.organizationId },
        select: this.roleResponseSelect(),
      });
    });
  }

  async invite(
    input: InviteStaffDto,
    actorUserId: string,
  ): Promise<{ id: string; email: string; expiresAt: Date }> {
    const tenant = this.requireTenant();
    const propertyIds = [...new Set(input.propertyIds)];
    await this.assertStaffManagement(actorUserId, tenant, propertyIds);
    await this.requireRole(input.roleId, tenant.organizationId);
    await this.requireActiveProperties(propertyIds, tenant.organizationId);

    const email = input.email.trim().toLowerCase();
    const sendCount = await this.redis.incrementWithExpiry(
      `staff:invite:send:${createHash('sha256').update(email).digest('hex')}`,
      15 * 60,
    );
    if (sendCount > 3) {
      throw new AppException(
        HttpStatus.TOO_MANY_REQUESTS,
        AppErrorCode.TOO_MANY_REQUESTS,
        'Too many staff invitations for this email; try again later',
      );
    }

    const existing = await this.prisma.user.findUnique({
      where: { email },
      select: {
        id: true,
        isActive: true,
        isSuperAdmin: true,
        emailVerifiedAt: true,
      },
    });
    if (
      existing &&
      (!existing.isActive || !existing.emailVerifiedAt || existing.isSuperAdmin)
    ) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.EMAIL_ALREADY_REGISTERED,
        'This email cannot be invited until its existing account is active',
      );
    }
    if (
      existing &&
      (await this.prisma.userMembership.findFirst({
        where: {
          organizationId: tenant.organizationId,
          userId: existing.id,
        },
        select: { id: true },
      }))
    ) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.DUPLICATE_RESOURCE,
        'This user already has a membership in the organization',
      );
    }

    const token = randomBytes(32).toString('base64url');
    const tokenHash = this.invitationKey(token);
    const expiresAt = new Date(Date.now() + INVITATION_TTL_SECONDS * 1000);
    const invitation: StaffInvitation = {
      organizationId: tenant.organizationId,
      invitedByUserId: actorUserId,
      email,
      name: input.name.trim(),
      roleId: input.roleId,
      propertyIds,
      existingUserId: existing?.id ?? null,
    };
    await this.redis.set(
      tokenHash,
      JSON.stringify(invitation),
      INVITATION_TTL_SECONDS,
    );

    try {
      await this.email.sendStaffInvitation(email, token);
    } catch (error) {
      await this.redis.delete(tokenHash);
      throw error;
    }

    return {
      id: tokenHash.slice('staff:invite:'.length),
      email,
      expiresAt,
    };
  }

  async updateMembership(
    membershipId: string,
    input: UpdateStaffMembershipDto,
    actorUserId: string,
  ) {
    if (input.roleId === undefined && input.propertyIds === undefined) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        'A role or property assignment change is required',
      );
    }

    const tenant = this.requireTenant();
    const current = await this.prisma.userMembership.findFirst({
      where: {
        id: membershipId,
        organizationId: tenant.organizationId,
        isActive: true,
      },
      select: {
        id: true,
        userId: true,
        roleId: true,
        assignments: { select: { propertyId: true } },
      },
    });
    if (!current) throw this.notFound();
    const nextPropertyIds =
      input.propertyIds === undefined
        ? current.assignments.map(({ propertyId }) => propertyId)
        : [...new Set(input.propertyIds)];
    await this.assertStaffManagement(actorUserId, tenant, [
      ...current.assignments.map(({ propertyId }) => propertyId),
      ...nextPropertyIds,
    ], true);
    await this.requireActiveProperties(nextPropertyIds, tenant.organizationId);
    if (input.roleId) await this.requireRole(input.roleId, tenant.organizationId);

    return this.prisma.$transaction(async (transaction) => {
      const updated = await transaction.userMembership.updateMany({
        where: {
          id: membershipId,
          organizationId: tenant.organizationId,
          isActive: true,
        },
        data: { roleId: input.roleId ?? current.roleId },
      });
      if (updated.count !== 1) throw this.notFound();

      if (input.propertyIds !== undefined) {
        await transaction.propertyAssignment.deleteMany({
          where: {
            organizationId: tenant.organizationId,
            membershipId,
          },
        });
        if (nextPropertyIds.length > 0) {
          await transaction.propertyAssignment.createMany({
            data: nextPropertyIds.map((propertyId) => ({
              organizationId: tenant.organizationId,
              propertyId,
              membershipId,
              userId: current.userId,
            })),
          });
        }
      }

      return transaction.userMembership.findFirstOrThrow({
        where: { id: membershipId, organizationId: tenant.organizationId },
        select: {
          id: true,
          role: { select: { id: true, key: true, name: true } },
          user: { select: { id: true, email: true, name: true, isActive: true } },
          assignments: { select: { propertyId: true } },
        },
      });
    });
  }

  async deactivateMembership(
    membershipId: string,
    actorUserId: string,
  ): Promise<{ id: string; isActive: false }> {
    const tenant = this.requireTenant();
    const membership = await this.prisma.userMembership.findFirst({
      where: { id: membershipId, organizationId: tenant.organizationId },
      select: {
        id: true,
        userId: true,
        assignments: { select: { propertyId: true } },
      },
    });
    if (!membership) throw this.notFound();
    if (membership.userId === actorUserId) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.RESOURCE_IN_USE,
        'You cannot deactivate your own membership',
      );
    }
    await this.assertStaffManagement(
      actorUserId,
      tenant,
      membership.assignments.map(({ propertyId }) => propertyId),
      true,
    );
    const result = await this.prisma.userMembership.updateMany({
      where: {
        id: membershipId,
        organizationId: tenant.organizationId,
        isActive: true,
      },
      data: { isActive: false },
    });
    if (result.count !== 1) throw this.notFound();
    return { id: membershipId, isActive: false };
  }

  async acceptInvitation(
    input: AcceptStaffInvitationDto,
  ): Promise<{ message: string; membershipId: string }> {
    const key = this.invitationKey(input.token);
    const stored = await this.redis.get(key);
    if (!stored) throw this.invalidInvitation();

    let invitation: StaffInvitation;
    try {
      invitation = JSON.parse(stored) as StaffInvitation;
    } catch {
      await this.redis.delete(key);
      throw this.invalidInvitation();
    }
    if (
      typeof invitation.organizationId !== 'string' ||
      typeof invitation.invitedByUserId !== 'string' ||
      typeof invitation.email !== 'string' ||
      typeof invitation.name !== 'string' ||
      typeof invitation.roleId !== 'string' ||
      !Array.isArray(invitation.propertyIds) ||
      !(
        invitation.existingUserId === null ||
        typeof invitation.existingUserId === 'string'
      )
    ) {
      await this.redis.delete(key);
      throw this.invalidInvitation();
    }
    if (!invitation.existingUserId && !input.password) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.VALIDATION_FAILED,
        'A password is required to finish creating the account',
      );
    }

    const consumed = await this.redis.consume(key);
    if (!consumed) throw this.invalidInvitation();
    const passwordHash =
      input.password && !invitation.existingUserId
        ? await this.hashPassword(input.password)
        : undefined;

    try {
      const membership = await this.prisma.$transaction(async (transaction) => {
        const organization = await transaction.organization.findFirst({
          where: { id: invitation.organizationId, isActive: true },
          select: { id: true },
        });
        if (!organization) throw this.invalidInvitation();
        await this.requireRoleInTransaction(
          transaction,
          invitation.roleId,
          invitation.organizationId,
        );
        await this.requireActivePropertiesInTransaction(
          transaction,
          invitation.propertyIds,
          invitation.organizationId,
        );

        let user;
        if (invitation.existingUserId) {
          user = await transaction.user.findFirst({
            where: {
              id: invitation.existingUserId,
              email: invitation.email,
              isActive: true,
              emailVerifiedAt: { not: null },
            },
            select: { id: true },
          });
          if (!user || passwordHash) throw this.invalidInvitation();
        } else {
          const existingUser = await transaction.user.findUnique({
            where: { email: invitation.email },
            select: { id: true },
          });
          if (existingUser || !passwordHash) {
            throw new AppException(
              HttpStatus.CONFLICT,
              AppErrorCode.EMAIL_ALREADY_REGISTERED,
              'The account changed after this invitation was issued',
            );
          }
          user = await transaction.user.create({
            data: {
              email: invitation.email,
              name: invitation.name,
              passwordHash,
              emailVerifiedAt: new Date(),
              isActive: true,
            },
            select: { id: true },
          });
        }

        const membership = await transaction.userMembership.create({
          data: {
            organizationId: invitation.organizationId,
            userId: user.id,
            roleId: invitation.roleId,
          },
        });
        if (invitation.propertyIds.length > 0) {
          await transaction.propertyAssignment.createMany({
            data: invitation.propertyIds.map((propertyId) => ({
              organizationId: invitation.organizationId,
              propertyId,
              membershipId: membership.id,
              userId: user.id,
            })),
          });
        }
        await transaction.auditEvent.create({
          data: {
            organizationId: invitation.organizationId,
            actorUserId: user.id,
            action: 'staff.invitation.accepted',
            entityType: 'UserMembership',
            entityId: membership.id,
            reason: 'Accepted staff invitation',
            metadata: { invitedByUserId: invitation.invitedByUserId },
          },
        });
        return membership;
      });

      return { message: 'Invitation accepted', membershipId: membership.id };
    } catch (error) {
      if (
        error instanceof Prisma.PrismaClientKnownRequestError &&
        error.code === 'P2002'
      ) {
        throw new AppException(
          HttpStatus.CONFLICT,
          AppErrorCode.DUPLICATE_RESOURCE,
          'This user already has a membership in the organization',
        );
      }
      throw error;
    }
  }

  private async assertStaffManagement(
    userId: string,
    tenant: TenantContextValue,
    propertyIds: string[],
    hideDeniedRecord = false,
  ): Promise<void> {
    const scope = [...new Set(propertyIds)];
    if (scope.length === 0) {
      if (
        !(await this.policy.can(userId, 'staff.manage', {
          tenantContext: tenant,
        }))
      ) {
        if (hideDeniedRecord) throw this.notFound();
        throw new AppException(
          HttpStatus.FORBIDDEN,
          AppErrorCode.FORBIDDEN,
          'Staff management permission is required',
        );
      }
      return;
    }

    for (const propertyId of scope) {
      if (
        !(await this.policy.can(userId, 'staff.manage', {
          propertyId,
          tenantContext: tenant,
        }))
      ) {
        throw this.notFound();
      }
    }
  }

  private async assertGrantPermissions(
    actorUserId: string,
    tenant: TenantContextValue,
    permissions: readonly string[],
  ): Promise<void> {
    const denied: string[] = [];
    for (const permission of permissions) {
      if (!this.isPermissionKey(permission)) {
        throw new AppException(
          HttpStatus.BAD_REQUEST,
          AppErrorCode.VALIDATION_FAILED,
          `Unknown permission: ${permission}`,
        );
      }
      if (
        !(await this.policy.can(actorUserId, permission, {
          tenantContext: tenant,
        }))
      ) {
        denied.push(permission);
      }
    }
    if (denied.length > 0) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.FORBIDDEN,
        `Cannot grant permission(s) the actor does not hold: ${denied.join(', ')}`,
      );
    }
  }

  private isPermissionKey(value: string): value is PermissionKey {
    return (PERMISSION_CATALOG as readonly string[]).includes(value);
  }

  private async findPermissionRows(permissions: readonly string[]) {
    const rows = await this.prisma.permission.findMany({
      where: { key: { in: [...permissions] } },
      select: { id: true, key: true },
    });
    if (rows.length !== permissions.length) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.VALIDATION_FAILED,
        'The permission catalog is not initialized. Contact your administrator.',
      );
    }
    return rows;
  }

  private roleResponseSelect(): Prisma.RoleSelect {
    return {
      id: true,
      key: true,
      name: true,
      isSystem: true,
      permissions: {
        select: { permission: { select: { key: true } } },
      },
    };
  }

  private roleKey(name: string): string {
    const key = name
      .trim()
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, '-')
      .replace(/^-+|-+$/g, '')
      .slice(0, 64);
    if (key.length < 2) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.VALIDATION_FAILED,
        'Role name must contain at least two letters or numbers',
      );
    }
    return key;
  }

  private async requireRole(roleId: string, organizationId: string) {
    const role = await this.prisma.role.findFirst({
      where: {
        id: roleId,
        OR: [{ organizationId: null }, { organizationId }],
        key: { notIn: STAFF_ROLES_EXCLUDED_FROM_INVITATIONS },
      },
      select: { id: true },
    });
    if (!role) throw this.notFound();
    return role;
  }

  private async requireRoleInTransaction(
    transaction: Prisma.TransactionClient,
    roleId: string,
    organizationId: string,
  ): Promise<void> {
    const role = await transaction.role.findFirst({
      where: {
        id: roleId,
        OR: [{ organizationId: null }, { organizationId }],
        key: { notIn: STAFF_ROLES_EXCLUDED_FROM_INVITATIONS },
      },
      select: { id: true },
    });
    if (!role) throw this.invalidInvitation();
  }

  private async requireActiveProperties(
    propertyIds: string[],
    organizationId: string,
  ): Promise<void> {
    if (propertyIds.length === 0) return;
    const properties = await this.prisma.property.findMany({
      where: {
        organizationId,
        id: { in: propertyIds },
        isActive: true,
      },
      select: { id: true },
    });
    if (properties.length !== propertyIds.length) throw this.notFound();
  }

  private async requireActivePropertiesInTransaction(
    transaction: Prisma.TransactionClient,
    propertyIds: string[],
    organizationId: string,
  ): Promise<void> {
    if (propertyIds.length === 0) return;
    const properties = await transaction.property.findMany({
      where: {
        organizationId,
        id: { in: propertyIds },
        isActive: true,
      },
      select: { id: true },
    });
    if (properties.length !== propertyIds.length) throw this.invalidInvitation();
  }

  private requireTenant(): TenantContextValue {
    const tenant = this.tenantContext.current();
    if (!tenant) {
      throw new AppException(
        HttpStatus.FORBIDDEN,
        AppErrorCode.FORBIDDEN,
        'Tenant context is required',
      );
    }
    return tenant;
  }

  private invitationKey(token: string): string {
    return `staff:invite:${createHash('sha256').update(token).digest('hex')}`;
  }

  private async hashPassword(password: string): Promise<string> {
    return argon2.hash(password, { type: argon2.argon2id });
  }

  private invalidInvitation(): AppException {
    return new AppException(
      HttpStatus.BAD_REQUEST,
      AppErrorCode.STAFF_INVITATION_INVALID,
      'Staff invitation is invalid or expired',
    );
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      'Resource not found',
    );
  }
}
