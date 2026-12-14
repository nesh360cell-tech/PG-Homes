import { HttpStatus, Injectable } from "@nestjs/common";
import { AppErrorCode } from "../../common/app-error-codes";
import { AppException } from "../../common/app-exception";
import { PrismaService } from "../../prisma/prisma.service";
import {
  TenantContextService,
  TenantContextValue,
} from "../../tenant/tenant-context.service";
import { sanitizeOffsets } from "../domain/reminder-schedule";
import { NotificationSettingsDto } from "../dto/notification-settings.dto";

const DEFAULT_SETTING = {
  emailWelcomeEnabled: false,
  emailRentInvoiceEnabled: false,
  emailRentReminderEnabled: false,
  whatsappWelcomeEnabled: false,
  whatsappRentReminderEnabled: false,
  reminderOffsetsDays: [3],
  sendHour: 10,
  timezone: "Asia/Kolkata",
  paymentInstructions: null,
} as const;

interface NotificationSettingValues {
  emailWelcomeEnabled?: boolean;
  emailRentInvoiceEnabled?: boolean;
  emailRentReminderEnabled?: boolean;
  whatsappWelcomeEnabled?: boolean;
  whatsappRentReminderEnabled?: boolean;
  reminderOffsetsDays?: number[];
  sendHour?: number;
  timezone?: string;
  paymentInstructions?: string | null;
}

@Injectable()
export class NotificationSettingsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
  ) {}

  async getOrganizationDefault() {
    const context = this.requireTenant();
    return this.getSetting(context.organizationId, null);
  }

  async putOrganizationDefault(
    input: NotificationSettingsDto,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    return this.putSetting(context.organizationId, null, input, actorUserId);
  }

  async getPropertyOverride(propertyId: string) {
    const context = this.requireTenant();
    await this.requireProperty(context.organizationId, propertyId);
    return this.getSetting(context.organizationId, propertyId);
  }

  async putPropertyOverride(
    propertyId: string,
    input: NotificationSettingsDto,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    await this.requireProperty(context.organizationId, propertyId);
    return this.putSetting(
      context.organizationId,
      propertyId,
      input,
      actorUserId,
    );
  }

  async resolveForNotification(
    organizationId: string,
    propertyId?: string | null,
  ) {
    if (propertyId) {
      const override = await this.prisma.notificationSetting.findFirst({
        where: { organizationId, propertyId },
      });
      if (override) return override;
    }
    const defaultSetting = await this.prisma.notificationSetting.findFirst({
      where: { organizationId, propertyId: null },
    });
    return defaultSetting ?? DEFAULT_SETTING;
  }

  private async getSetting(organizationId: string, propertyId: string | null) {
    const setting = await this.prisma.notificationSetting.findFirst({
      where: { organizationId, propertyId },
    });
    return (
      setting ?? {
        ...DEFAULT_SETTING,
        organizationId,
        propertyId,
      }
    );
  }

  private async putSetting(
    organizationId: string,
    propertyId: string | null,
    input: NotificationSettingsDto,
    actorUserId: string,
  ) {
    const data = this.updateData(input);
    if (Object.keys(data).length === 0) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.EMPTY_UPDATE,
        "At least one notification setting is required",
      );
    }
    const existing = await this.prisma.notificationSetting.findFirst({
      where: { organizationId, propertyId },
    });
    const row = existing
      ? await this.prisma.notificationSetting.update({
          where: { id: existing.id },
          data,
        })
      : await this.prisma.notificationSetting.create({
          data: {
            organizationId,
            propertyId,
            ...data,
          },
        });
    await this.prisma.auditEvent.create({
      data: {
        organizationId,
        propertyId: propertyId ?? undefined,
        actorUserId,
        action: "notification_settings.updated",
        entityType: "NotificationSetting",
        entityId: row.id,
        metadata: { changedFields: Object.keys(data) },
      },
    });
    return row;
  }

  private updateData(
    input: NotificationSettingsDto,
  ): NotificationSettingValues {
    const data: NotificationSettingValues = {};
    if (input.emailWelcomeEnabled !== undefined) {
      data.emailWelcomeEnabled = input.emailWelcomeEnabled;
    }
    if (input.emailRentInvoiceEnabled !== undefined) {
      data.emailRentInvoiceEnabled = input.emailRentInvoiceEnabled;
    }
    if (input.emailRentReminderEnabled !== undefined) {
      data.emailRentReminderEnabled = input.emailRentReminderEnabled;
    }
    if (input.whatsappWelcomeEnabled !== undefined) {
      data.whatsappWelcomeEnabled = input.whatsappWelcomeEnabled;
    }
    if (input.whatsappRentReminderEnabled !== undefined) {
      data.whatsappRentReminderEnabled = input.whatsappRentReminderEnabled;
    }
    if (input.reminderOffsetsDays !== undefined) {
      data.reminderOffsetsDays = sanitizeOffsets(input.reminderOffsetsDays);
    }
    if (input.sendHour !== undefined) data.sendHour = input.sendHour;
    if (input.timezone !== undefined) data.timezone = input.timezone;
    if (input.paymentInstructions !== undefined) {
      data.paymentInstructions = input.paymentInstructions;
    }
    return data;
  }

  private async requireProperty(
    organizationId: string,
    propertyId: string,
  ): Promise<void> {
    const property = await this.prisma.property.findFirst({
      where: { id: propertyId, organizationId },
      select: { id: true },
    });
    if (!property) throw this.notFound();
  }

  private requireTenant(): TenantContextValue {
    const context = this.tenantContext.current();
    if (!context) throw this.notFound();
    return context;
  }

  private notFound(): AppException {
    return new AppException(
      HttpStatus.NOT_FOUND,
      AppErrorCode.NOT_FOUND,
      "Resource not found",
    );
  }
}
