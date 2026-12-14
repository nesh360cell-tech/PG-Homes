import { createHash, randomBytes, randomUUID } from "node:crypto";
import * as argon2 from "argon2";
import { HttpStatus, Injectable, Optional } from "@nestjs/common";
import {
  NotificationChannel,
  NotificationType,
  Prisma,
} from "../prisma/generated-prisma";
import { AppErrorCode } from "../common/app-error-codes";
import { AppException } from "../common/app-exception";
import { Page, paginate } from "../common/pagination";
import { PolicyService } from "../authorization/policy.service";
import { EmailVerificationService } from "../auth/email-verification.service";
import { PrismaService } from "../prisma/prisma.service";
import { RedisService } from "../redis/redis.service";
import {
  TenantContextService,
  TenantContextValue,
} from "./tenant-context.service";
import {
  AcceptResidentInvitationDto,
  CommunicationPreferencesDto,
  CreateTenantDto,
  PaymentReminderDto,
  TenantListQueryDto,
  UpdateTenantDto,
} from "./dto/tenant.dto";
import { NotificationsService } from "../communications/notifications.service";
import { IntegrationsService } from "../communications/integrations/integrations.service";
import { notificationKey } from "../communications/domain/idempotency";

const RESIDENT_INVITATION_TTL_SECONDS = 24 * 60 * 60;

interface ResidentInvitation {
  organizationId: string;
  propertyId: string;
  tenantId: string;
  invitedByUserId: string;
  email: string;
}

@Injectable()
export class TenantService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly redis: RedisService,
    private readonly email: EmailVerificationService,
    private readonly tenantContext: TenantContextService,
    private readonly policy: PolicyService,
    @Optional() private readonly notifications?: NotificationsService,
    @Optional() private readonly integrations?: IntegrationsService,
  ) {}

  async list(query: TenantListQueryDto): Promise<Page<unknown>> {
    const tenant = this.requireTenant();
    if (query.propertyId) {
      await this.assertPropertyPermission(
        tenant.userId,
        tenant,
        "tenant.read",
        query.propertyId,
      );
    } else if (
      !(await this.policy.can(tenant.userId, "tenant.read", {
        tenantContext: tenant,
      }))
    ) {
      throw this.notFound();
    }

    const where: Prisma.TenantWhereInput = {
      organizationId: tenant.organizationId,
      ...(query.propertyId ? { propertyId: query.propertyId } : {}),
    };
    return paginate(
      query.page,
      query.limit,
      (skip, take) =>
        this.prisma.tenant.findMany({
          where,
          skip,
          take,
          orderBy: { createdAt: "desc" },
          select: {
            id: true,
            propertyId: true,
            userId: true,
            firstName: true,
            lastName: true,
            email: true,
            phone: true,
            dateOfBirth: true,
            whatsappConsentAt: true,
            whatsappConsentSource: true,
            whatsappOptedOutAt: true,
            emailOptedOutAt: true,
            isActive: true,
            createdAt: true,
            updatedAt: true,
          },
        }),
      () => this.prisma.tenant.count({ where }),
    );
  }

  async getMyProfile(userId: string) {
    const context = this.requireTenant();
    if (context.roleKey !== "resident") throw this.notFound();

    const now = new Date();
    const record = await this.prisma.tenant.findFirst({
      where: {
        organizationId: context.organizationId,
        userId,
        isActive: true,
        propertyId: { not: null },
      },
      select: {
        id: true,
        propertyId: true,
        firstName: true,
        lastName: true,
        email: true,
        phone: true,
        whatsappConsentAt: true,
        whatsappConsentSource: true,
        whatsappOptedOutAt: true,
        emailOptedOutAt: true,
        property: { select: { id: true, name: true, address: true } },
        allocations: {
          where: {
            status: "ACTIVE",
            startedAt: { lte: now },
            OR: [{ endedAt: null }, { endedAt: { gt: now } }],
          },
          orderBy: { startedAt: "desc" },
          take: 1,
          select: {
            id: true,
            status: true,
            startedAt: true,
            endedAt: true,
            rentAmountPaise: true,
            depositAmountPaise: true,
            bed: {
              select: {
                name: true,
                room: {
                  select: {
                    name: true,
                    floor: {
                      select: {
                        name: true,
                        building: { select: { name: true } },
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
    if (!record?.propertyId) throw this.notFound();
    await this.assertPropertyPermission(
      userId,
      context,
      "tenant.read",
      record.propertyId,
      { ownerUserId: userId },
    );

    const { allocations, ...profile } = record;
    return { ...profile, currentAllocation: allocations[0] ?? null };
  }

  async get(tenantId: string, userId: string) {
    const context = this.requireTenant();
    const record = await this.prisma.tenant.findFirst({
      where: {
        id: tenantId,
        organizationId: context.organizationId,
        ...(context.roleKey === "resident" ? { userId } : {}),
      },
    });
    if (!record?.propertyId) throw this.notFound();
    await this.assertPropertyPermission(
      userId,
      context,
      "tenant.read",
      record.propertyId,
      context.roleKey === "resident" ? { ownerUserId: userId } : undefined,
    );
    const canReadIdProof = await this.policy.can(
      userId,
      "tenant.idproof.read",
      {
        propertyId: record.propertyId,
        tenantContext: context,
        recordState:
          context.roleKey === "resident" ? { ownerUserId: userId } : undefined,
      },
    );
    const { governmentIdDocumentUrl, ...safeRecord } = record;
    return {
      ...safeRecord,
      ...(canReadIdProof
        ? { hasGovernmentIdDocument: Boolean(governmentIdDocumentUrl) }
        : {}),
    };
  }

  async openGovernmentIdDocument(tenantId: string, userId: string) {
    const context = this.requireTenant();
    const record = await this.prisma.tenant.findFirst({
      where: {
        id: tenantId,
        organizationId: context.organizationId,
        ...(context.roleKey === "resident" ? { userId } : {}),
      },
      select: {
        id: true,
        propertyId: true,
        governmentIdDocumentUrl: true,
      },
    });
    if (!record?.propertyId || !record.governmentIdDocumentUrl) {
      throw this.notFound();
    }
    if (
      !(await this.policy.can(userId, "tenant.idproof.read", {
        propertyId: record.propertyId,
        tenantContext: context,
        recordState:
          context.roleKey === "resident" ? { ownerUserId: userId } : undefined,
      }))
    ) {
      throw this.notFound();
    }
    await this.prisma.auditEvent.create({
      data: {
        organizationId: context.organizationId,
        propertyId: record.propertyId,
        actorUserId: userId,
        action: "tenant.idproof.opened",
        entityType: "Tenant",
        entityId: record.id,
      },
    });
    return { url: record.governmentIdDocumentUrl };
  }

  async create(input: CreateTenantDto, userId: string) {
    const context = this.requireTenant();
    await this.assertPropertyPermission(
      userId,
      context,
      "tenant.update",
      input.propertyId,
    );
    await this.requireActiveProperty(input.propertyId, context.organizationId);

    try {
      return await this.prisma.tenant.create({
        data: {
          organizationId: context.organizationId,
          propertyId: input.propertyId,
          firstName: input.firstName,
          lastName: input.lastName,
          email: input.email ?? null,
          phone: input.phone ?? null,
          dateOfBirth: input.dateOfBirth ? new Date(input.dateOfBirth) : null,
        },
        select: {
          id: true,
          organizationId: true,
          propertyId: true,
          firstName: true,
          lastName: true,
          email: true,
          phone: true,
          dateOfBirth: true,
          whatsappConsentAt: true,
          whatsappConsentSource: true,
          whatsappOptedOutAt: true,
          emailOptedOutAt: true,
          isActive: true,
          createdAt: true,
        },
      });
    } catch (error) {
      this.mapUniqueConflict(
        error,
        "A tenant with these details already exists",
      );
    }
  }

  async update(tenantId: string, input: UpdateTenantDto, userId: string) {
    const context = this.requireTenant();
    const now = new Date();
    if (
      input.firstName === undefined &&
      input.lastName === undefined &&
      input.email === undefined &&
      input.phone === undefined &&
      input.dateOfBirth === undefined &&
      input.propertyId === undefined
    ) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        "At least one tenant profile field is required",
      );
    }

    const current = await this.prisma.tenant.findFirst({
      where: {
        id: tenantId,
        organizationId: context.organizationId,
        ...(context.roleKey === "resident" ? { userId } : {}),
      },
      select: {
        id: true,
        propertyId: true,
        userId: true,
        email: true,
        allocations: {
          where: {
            status: "ACTIVE",
            startedAt: { lte: now },
            OR: [{ endedAt: null }, { endedAt: { gt: now } }],
          },
          select: { id: true },
          take: 1,
        },
      },
    });
    if (!current) throw this.notFound();
    if (
      current.userId &&
      input.email !== undefined &&
      input.email !== current.email
    ) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.RESOURCE_IN_USE,
        "Update the resident login email through a verified account change",
      );
    }
    if (current.propertyId) {
      await this.assertPropertyPermission(
        userId,
        context,
        "tenant.update",
        current.propertyId,
        context.roleKey === "resident" ? { ownerUserId: userId } : undefined,
      );
    } else if (input.propertyId === undefined) {
      throw this.notFound();
    }

    if (
      input.propertyId !== undefined &&
      input.propertyId !== current.propertyId
    ) {
      if (current.propertyId || current.allocations.length > 0) {
        throw new AppException(
          HttpStatus.CONFLICT,
          AppErrorCode.RESOURCE_IN_USE,
          "A tenant property can only be assigned before allocation",
        );
      }
      await this.assertPropertyPermission(
        userId,
        context,
        "tenant.update",
        input.propertyId,
      );
      await this.requireActiveProperty(
        input.propertyId,
        context.organizationId,
      );
    }

    const data: Prisma.TenantUpdateManyMutationInput = {
      ...(input.firstName !== undefined ? { firstName: input.firstName } : {}),
      ...(input.lastName !== undefined ? { lastName: input.lastName } : {}),
      ...(input.email !== undefined ? { email: input.email } : {}),
      ...(input.phone !== undefined ? { phone: input.phone } : {}),
      ...(input.dateOfBirth !== undefined
        ? {
            dateOfBirth: input.dateOfBirth ? new Date(input.dateOfBirth) : null,
          }
        : {}),
      ...(input.propertyId !== undefined
        ? { propertyId: input.propertyId }
        : {}),
    };

    const result = await this.prisma.tenant.updateMany({
      where: {
        id: tenantId,
        organizationId: context.organizationId,
        ...(context.roleKey === "resident" ? { userId } : {}),
      },
      data,
    });
    if (result.count !== 1) throw this.notFound();
    return this.prisma.tenant.findFirstOrThrow({
      where: { id: tenantId, organizationId: context.organizationId },
      select: {
        id: true,
        propertyId: true,
        userId: true,
        firstName: true,
        lastName: true,
        email: true,
        phone: true,
        dateOfBirth: true,
        whatsappConsentAt: true,
        whatsappConsentSource: true,
        whatsappOptedOutAt: true,
        emailOptedOutAt: true,
        isActive: true,
        updatedAt: true,
      },
    });
  }

  async updateCommunicationPreferences(
    tenantId: string,
    input: CommunicationPreferencesDto,
    userId: string,
  ) {
    const context = this.requireTenant();
    if (
      input.whatsappConsent === undefined &&
      input.emailOptOut === undefined
    ) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        "At least one communication preference is required",
      );
    }
    const tenant = await this.prisma.tenant.findFirst({
      where: {
        id: tenantId,
        organizationId: context.organizationId,
      },
      select: { id: true, propertyId: true },
    });
    if (!tenant?.propertyId) throw this.notFound();
    await this.assertPropertyPermission(
      userId,
      context,
      "tenant.update",
      tenant.propertyId,
    );
    const now = new Date();
    const data: Prisma.TenantUpdateManyMutationInput = {};
    if (input.whatsappConsent !== undefined) {
      if (input.whatsappConsent) {
        data.whatsappConsentAt = now;
        data.whatsappConsentSource = "manual_by_staff";
        data.whatsappOptedOutAt = null;
      } else {
        data.whatsappConsentAt = null;
        data.whatsappConsentSource = null;
        data.whatsappOptedOutAt = now;
      }
    }
    if (input.emailOptOut !== undefined) {
      data.emailOptedOutAt = input.emailOptOut ? now : null;
    }
    const updated = await this.prisma.tenant.updateMany({
      where: {
        id: tenantId,
        organizationId: context.organizationId,
      },
      data,
    });
    if (updated.count !== 1) throw this.notFound();
    await this.prisma.auditEvent.create({
      data: {
        organizationId: context.organizationId,
        propertyId: tenant.propertyId,
        actorUserId: userId,
        action: "tenant.communication_preferences.updated",
        entityType: "Tenant",
        entityId: tenantId,
        metadata: {
          whatsappConsent: input.whatsappConsent,
          emailOptOut: input.emailOptOut,
        },
      },
    });
    return this.prisma.tenant.findFirstOrThrow({
      where: { id: tenantId, organizationId: context.organizationId },
      select: {
        id: true,
        whatsappConsentAt: true,
        whatsappConsentSource: true,
        whatsappOptedOutAt: true,
        emailOptedOutAt: true,
      },
    });
  }

  async sendPaymentReminder(
    tenantId: string,
    input: PaymentReminderDto,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    const resident = await this.prisma.tenant.findFirst({
      where: {
        id: tenantId,
        organizationId: context.organizationId,
      },
      select: {
        id: true,
        propertyId: true,
        email: true,
        firstName: true,
        lastName: true,
      },
    });
    if (!resident?.propertyId) throw this.notFound();
    if (
      !(await this.policy.can(actorUserId, "invoice.manage", {
        propertyId: resident.propertyId,
        tenantContext: context,
      }))
    ) {
      throw this.notFound();
    }

    const invoice = await this.prisma.invoice.findFirst({
      where: {
        id: input.invoiceId,
        organizationId: context.organizationId,
        tenantId: resident.id,
        kind: "RENT",
        status: { in: ["ISSUED", "PARTIALLY_PAID", "OVERDUE"] },
        allocation: {
          is: {
            tenantId: resident.id,
            bed: {
              is: {
                room: {
                  is: {
                    floor: {
                      is: {
                        building: {
                          is: { propertyId: resident.propertyId },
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
      select: { id: true, number: true, dueAt: true, allocationId: true },
    });
    if (!invoice) throw this.notFound();
    if (!resident.email?.trim()) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.VALIDATION_FAILED,
        "The tenant has no stored email address",
      );
    }

    if (!this.notifications || !this.integrations) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.INTEGRATION_NOT_CONFIGURED,
        "Connect your business email in Communication Setup",
      );
    }
    if (
      !(await this.integrations.getUsableEmailSettings(context.organizationId))
    ) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.INTEGRATION_NOT_CONFIGURED,
        "Connect your business email in Communication Setup",
      );
    }
    const organization = await this.prisma.organization.findFirst({
      where: { id: context.organizationId },
      select: { name: true },
    });
    await this.prisma.auditEvent.create({
      data: {
        organizationId: context.organizationId,
        propertyId: resident.propertyId,
        actorUserId,
        action: "tenant.payment_reminder.sent",
        entityType: "Tenant",
        entityId: resident.id,
        reason: "Sent rent payment reminder",
        metadata: { invoiceId: invoice.id, invoiceNumber: invoice.number },
      },
    });
    try {
      await this.notifications.enqueue({
        organizationId: context.organizationId,
        propertyId: resident.propertyId,
        tenantId: resident.id,
        invoiceId: invoice.id,
        allocationId: invoice.allocationId,
        channel: NotificationChannel.EMAIL,
        type: NotificationType.RENT_REMINDER,
        idempotencyKey: notificationKey.manualReminder(
          "EMAIL",
          invoice.id,
          randomUUID(),
        ),
        payload: {
          recipient: resident.email.trim(),
          templateName: "rent-reminder",
          params: {
            tenantName: `${resident.firstName} ${resident.lastName}`.trim(),
            businessName: organization?.name ?? "Oak Tree Homes",
          },
        },
      });
    } catch {
      return { tenantId: resident.id, invoiceId: invoice.id };
    }
    return { tenantId: resident.id, invoiceId: invoice.id };
  }

  async inviteResident(
    tenantId: string,
    reason: string,
    actorUserId: string,
  ): Promise<{ tenantId: string; email: string; expiresAt: Date }> {
    const context = this.requireTenant();
    const resident = await this.prisma.tenant.findFirst({
      where: {
        id: tenantId,
        organizationId: context.organizationId,
        isActive: true,
        userId: null,
      },
      select: {
        id: true,
        propertyId: true,
        email: true,
        firstName: true,
        lastName: true,
      },
    });
    if (!resident?.propertyId || !resident.email) throw this.notFound();
    await this.assertPropertyPermission(
      actorUserId,
      context,
      "tenant.update",
      resident.propertyId,
    );

    const email = resident.email.trim().toLowerCase();
    const sendCount = await this.redis.incrementWithExpiry(
      `resident:invite:send:${createHash("sha256").update(email).digest("hex")}`,
      15 * 60,
    );
    if (sendCount > 3) {
      throw new AppException(
        HttpStatus.TOO_MANY_REQUESTS,
        AppErrorCode.TOO_MANY_REQUESTS,
        "Too many resident invitations for this email; try again later",
      );
    }
    const existingUser = await this.prisma.user.findUnique({
      where: { email },
      select: { id: true },
    });
    if (existingUser) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.EMAIL_ALREADY_REGISTERED,
        "This email already has an account; use the existing account instead",
      );
    }

    const token = randomBytes(32).toString("base64url");
    const key = this.invitationKey(token);
    const expiresAt = new Date(
      Date.now() + RESIDENT_INVITATION_TTL_SECONDS * 1000,
    );
    const invitation: ResidentInvitation = {
      organizationId: context.organizationId,
      propertyId: resident.propertyId,
      tenantId: resident.id,
      invitedByUserId: actorUserId,
      email,
    };
    await this.redis.set(
      key,
      JSON.stringify(invitation),
      RESIDENT_INVITATION_TTL_SECONDS,
    );
    try {
      await this.email.sendResidentInvitation(email, token);
    } catch (error) {
      await this.redis.delete(key);
      throw error;
    }

    await this.prisma.auditEvent.create({
      data: {
        organizationId: context.organizationId,
        propertyId: resident.propertyId,
        actorUserId,
        action: "tenant.resident_invitation.sent",
        entityType: "Tenant",
        entityId: resident.id,
        reason: reason.trim(),
        metadata: { propertyId: resident.propertyId, email },
      },
    });
    return { tenantId: resident.id, email, expiresAt };
  }

  async acceptResidentInvitation(
    input: AcceptResidentInvitationDto,
  ): Promise<{ message: string; tenantId: string }> {
    const key = this.invitationKey(input.token);
    const stored = await this.redis.get(key);
    if (!stored) throw this.invalidInvitation();

    let invitation: ResidentInvitation;
    try {
      invitation = JSON.parse(stored) as ResidentInvitation;
    } catch {
      await this.redis.delete(key);
      throw this.invalidInvitation();
    }
    if (
      typeof invitation.organizationId !== "string" ||
      typeof invitation.propertyId !== "string" ||
      typeof invitation.tenantId !== "string" ||
      typeof invitation.invitedByUserId !== "string" ||
      typeof invitation.email !== "string"
    ) {
      await this.redis.delete(key);
      throw this.invalidInvitation();
    }

    const consumed = await this.redis.consume(key);
    if (!consumed) throw this.invalidInvitation();
    const passwordHash = await argon2.hash(input.password, {
      type: argon2.argon2id,
    });

    try {
      await this.prisma.$transaction(async (transaction) => {
        const [organization, property, resident, role] = await Promise.all([
          transaction.organization.findFirst({
            where: { id: invitation.organizationId, isActive: true },
            select: { id: true },
          }),
          transaction.property.findFirst({
            where: {
              id: invitation.propertyId,
              organizationId: invitation.organizationId,
              isActive: true,
            },
            select: { id: true },
          }),
          transaction.tenant.findFirst({
            where: {
              id: invitation.tenantId,
              organizationId: invitation.organizationId,
              propertyId: invitation.propertyId,
              email: invitation.email,
              userId: null,
              isActive: true,
            },
            select: { id: true, firstName: true, lastName: true },
          }),
          transaction.role.findFirst({
            where: {
              organizationId: null,
              key: "resident",
              isSystem: true,
            },
            select: { id: true },
          }),
        ]);
        if (!organization || !property || !resident || !role) {
          throw this.invalidInvitation();
        }

        const user = await transaction.user.create({
          data: {
            email: invitation.email,
            name: `${resident.firstName} ${resident.lastName}`.trim(),
            passwordHash,
            emailVerifiedAt: new Date(),
          },
          select: { id: true },
        });
        const membership = await transaction.userMembership.create({
          data: {
            organizationId: invitation.organizationId,
            userId: user.id,
            roleId: role.id,
          },
          select: { id: true },
        });
        await transaction.propertyAssignment.create({
          data: {
            organizationId: invitation.organizationId,
            propertyId: invitation.propertyId,
            membershipId: membership.id,
            userId: user.id,
          },
        });
        const linked = await transaction.tenant.updateMany({
          where: {
            id: invitation.tenantId,
            organizationId: invitation.organizationId,
            propertyId: invitation.propertyId,
            userId: null,
            isActive: true,
          },
          data: { userId: user.id },
        });
        if (linked.count !== 1) throw this.invalidInvitation();
        await transaction.auditEvent.create({
          data: {
            organizationId: invitation.organizationId,
            propertyId: invitation.propertyId,
            actorUserId: user.id,
            action: "tenant.resident_invitation.accepted",
            entityType: "Tenant",
            entityId: invitation.tenantId,
            reason: "Accepted one-time resident invitation",
            metadata: { invitedByUserId: invitation.invitedByUserId },
          },
        });
      });
    } catch (error) {
      if (
        error instanceof Prisma.PrismaClientKnownRequestError &&
        error.code === "P2002"
      ) {
        throw new AppException(
          HttpStatus.CONFLICT,
          AppErrorCode.EMAIL_ALREADY_REGISTERED,
          "This resident account could not be created for the supplied email",
        );
      }
      throw error;
    }

    return {
      message: "Resident account created",
      tenantId: invitation.tenantId,
    };
  }

  private async assertPropertyPermission(
    userId: string,
    context: TenantContextValue,
    permission: "tenant.read" | "tenant.update",
    propertyId: string,
    recordState?: { ownerUserId: string },
  ): Promise<void> {
    if (
      !(await this.policy.can(userId, permission, {
        propertyId,
        recordState,
        tenantContext: context,
      }))
    ) {
      throw this.notFound();
    }
  }

  private async requireActiveProperty(
    propertyId: string,
    organizationId: string,
  ): Promise<void> {
    const property = await this.prisma.property.findFirst({
      where: { id: propertyId, organizationId, isActive: true },
      select: { id: true },
    });
    if (!property) throw this.notFound();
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

  private invitationKey(token: string): string {
    return `resident:invite:${createHash("sha256").update(token).digest("hex")}`;
  }

  private invalidInvitation(): AppException {
    return new AppException(
      HttpStatus.BAD_REQUEST,
      AppErrorCode.RESIDENT_INVITATION_INVALID,
      "Resident invitation is invalid or expired",
    );
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      "Resource not found",
    );
  }

  private mapUniqueConflict(error: unknown, message: string): never {
    if (
      error instanceof Prisma.PrismaClientKnownRequestError &&
      error.code === "P2002"
    ) {
      throw new AppException(
        HttpStatus.CONFLICT,
        AppErrorCode.DUPLICATE_RESOURCE,
        message,
      );
    }
    throw error;
  }
}
