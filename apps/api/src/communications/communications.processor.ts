import { Injectable, Logger, Optional } from "@nestjs/common";
import { Processor, WorkerHost } from "@nestjs/bullmq";
import { Job } from "bullmq";
import { BillingService } from "../billing/billing.service";
import {
  AllocationStatus,
  InvoiceStatus,
  NotificationChannel,
  NotificationStatus,
  NotificationType,
  Prisma,
  WhatsAppTemplateStatus,
  WhatsAppTemplateType,
} from "../prisma/generated-prisma";
import { PrismaService } from "../prisma/prisma.service";
import { renderRentEmail, renderWelcomeEmail } from "./domain/email-templates";
import { formatIstDate, formatRupees, formatUtcDay } from "./domain/format";
import {
  OrgMailDeliveryError,
  OrgMailerService,
  OrgSmtpSettings,
} from "./email/org-mailer.service";
import { IntegrationsService } from "./integrations/integrations.service";
import { NotificationSettingsService } from "./settings/notification-settings.service";
import { COMMUNICATIONS_QUEUE } from "./communications.constants";
import { notificationKey } from "./domain/idempotency";
import { reminderOffsetsDue } from "./domain/reminder-schedule";
import { NotificationsService } from "./notifications.service";
import { WhatsAppCloudClient, WhatsAppCloudError } from "./whatsapp/whatsapp-cloud.client";
import { normalizeToE164 } from "./domain/phone";
import { WHATSAPP_TEMPLATES, WhatsAppTemplateKey } from "./domain/whatsapp-templates";
import { WhatsAppWebhookService } from "./whatsapp/whatsapp-webhook.service";

interface CommunicationsJob {
  organizationId?: string;
  notificationLogId?: string;
  payload?: { entry?: unknown };
}

@Processor(COMMUNICATIONS_QUEUE, { concurrency: 2 })
@Injectable()
export class CommunicationsProcessor extends WorkerHost {
  private readonly logger = new Logger(CommunicationsProcessor.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly integrations: IntegrationsService,
    private readonly settings: NotificationSettingsService,
    private readonly billing: BillingService,
    private readonly mailer: OrgMailerService,
    @Optional() private readonly notifications?: NotificationsService,
    @Optional() private readonly whatsapp?: WhatsAppCloudClient,
    @Optional() private readonly whatsappWebhook?: WhatsAppWebhookService,
  ) {
    super();
  }

  async process(job: Job<CommunicationsJob>): Promise<void> {
    if (job.name === "whatsapp-webhook-event") {
      if (!this.whatsappWebhook || !job.data.payload) {
        throw new Error("WhatsApp webhook processor is unavailable");
      }
      await this.whatsappWebhook.processPayload(job.data.payload);
      return;
    }
    if (job.name === "rent-reminder-scan") {
      await this.scanRentReminders(new Date());
      return;
    }
    if (job.name !== "send") {
      throw new Error(`Unsupported communications job: ${job.name}`);
    }
    if (!job.data.organizationId || !job.data.notificationLogId) {
      throw new Error("Notification job is missing its identifiers");
    }
    const log = await this.prisma.notificationLog.findFirst({
      where: {
        id: job.data.notificationLogId,
        organizationId: job.data.organizationId,
      },
      include: {
        property: { select: { id: true, name: true } },
        tenant: {
          select: {
            id: true,
            firstName: true,
            lastName: true,
            isActive: true,
            emailOptedOutAt: true,
            whatsappConsentAt: true,
            whatsappOptedOutAt: true,
            phone: true,
            property: { select: { name: true } },
          },
        },
        invoice: {
          select: {
            id: true,
            number: true,
            status: true,
            totalPaise: true,
            dueAt: true,
            tenantId: true,
            allocationId: true,
          },
        },
        allocation: {
          select: {
            id: true,
            status: true,
            tenantId: true,
            startedAt: true,
            expectedMoveOutDate: true,
            bed: {
              select: {
                name: true,
                room: { select: { name: true } },
              },
            },
          },
        },
      },
    });
    if (!log || log.status !== NotificationStatus.QUEUED) return;

    const skipReason = await this.preflight(log);
    if (skipReason) {
      await this.markSkipped(log.id, skipReason);
      return;
    }

    const setting = await this.settings.resolveForNotification(
      log.organizationId,
      log.propertyId,
    );
    const flagEnabled = this.settingFlag(log.type, log.channel, setting);
    if (log.type !== NotificationType.TEST && !flagEnabled) {
      await this.markSkipped(
        log.id,
        log.channel === NotificationChannel.WHATSAPP
          ? "whatsapp_setting_disabled"
          : "Notification setting is disabled",
      );
      return;
    }

    if (log.channel === NotificationChannel.WHATSAPP) {
      await this.processWhatsApp(log);
      return;
    }
    if (log.channel !== NotificationChannel.EMAIL) {
      await this.markSkipped(log.id, "Notification channel is unsupported");
      return;
    }

    let smtp: OrgSmtpSettings | null;
    try {
      smtp = await this.integrations.getUsableEmailSettings(log.organizationId);
    } catch (error) {
      this.logger.error(
        "Could not load usable email integration",
        error instanceof Error ? error.stack : undefined,
      );
      await this.markSkipped(log.id, "Email integration is unavailable");
      return;
    }
    if (!smtp) {
      await this.markSkipped(log.id, "Email integration is not connected");
      return;
    }

    const params = this.params(log.params);
    let message;
    try {
      message = await this.renderMessage(log, setting, params, smtp);
    } catch (error) {
      this.logger.error(
        "Could not render notification",
        error instanceof Error ? error.stack : undefined,
      );
      await this.markSkipped(log.id, "Notification payload is incomplete");
      return;
    }

    const sending = await this.prisma.notificationLog.update({
      where: { id: log.id },
      data: {
        status: NotificationStatus.SENDING,
        attempts: { increment: 1 },
        lastAttemptAt: new Date(),
      },
      select: { attempts: true },
    });

    try {
      const result = await this.mailer.send(smtp, {
        to: log.recipient,
        subject: message.subject,
        text: message.text,
        html: message.html,
      });
      await this.prisma.notificationLog.update({
        where: { id: log.id },
        data: {
          status: NotificationStatus.SENT,
          providerMessageId: result.messageId || null,
          sentAt: new Date(),
          failureCode: null,
          failureReason: null,
          skipReason: null,
        },
      });
    } catch (error) {
      if (error instanceof OrgMailDeliveryError && error.temporary === false) {
        await this.markFailed(log.id, error.failureCode, error.message);
        return;
      }
      const failureCode =
        error instanceof OrgMailDeliveryError
          ? error.failureCode
          : "SMTP_TEMPORARY";
      const failureReason =
        error instanceof OrgMailDeliveryError
          ? error.message
          : "The SMTP server could not send the email.";
      await this.markTemporaryFailure(
        log.id,
        sending.attempts,
        failureCode,
        failureReason,
      );
      throw error;
    }
  }

  async scanRentReminders(now = new Date()): Promise<void> {
    if (!this.notifications) return;
    const organizations = await this.prisma.organization.findMany({
      where: {
        isActive: true,
        notificationSettings: {
          some: {
            OR: [
              { emailRentReminderEnabled: true },
              { whatsappRentReminderEnabled: true },
            ],
          },
        },
      },
      select: { id: true, name: true },
    });
    for (const organization of organizations) {
      const propertyPageSize = 100;
      let propertySkip = 0;
      while (true) {
        const properties = await this.prisma.property.findMany({
          where: {
            organizationId: organization.id,
            isActive: true,
          },
          select: { id: true, name: true },
          orderBy: { id: "asc" },
          skip: propertySkip,
          take: propertyPageSize,
        });
        if (properties.length === 0) break;
        for (const property of properties) {
          const setting = await this.settings.resolveForNotification(
            organization.id,
            property.id,
          );
          if (
            !setting.emailRentReminderEnabled &&
            !setting.whatsappRentReminderEnabled
          ) {
            continue;
          }
          const invoicePageSize = 100;
          let invoiceSkip = 0;
          while (true) {
            const invoices = await this.prisma.invoice.findMany({
              where: {
                organizationId: organization.id,
                kind: "RENT",
                status: {
                  in: [
                    InvoiceStatus.ISSUED,
                    InvoiceStatus.PARTIALLY_PAID,
                    InvoiceStatus.OVERDUE,
                  ],
                },
                dueAt: { not: null },
                allocation: {
                  is: {
                    organizationId: organization.id,
                    status: AllocationStatus.ACTIVE,
                    tenant: { is: { isActive: true } },
                    bed: {
                      is: {
                        room: {
                          is: {
                            floor: {
                              is: {
                                building: {
                                  is: { propertyId: property.id },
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
              select: {
                id: true,
                dueAt: true,
                tenantId: true,
                allocationId: true,
                tenant: {
                  select: {
                    email: true,
                    phone: true,
                    firstName: true,
                    lastName: true,
                  },
                },
              },
              orderBy: { id: "asc" },
              skip: invoiceSkip,
              take: invoicePageSize,
            });
            if (invoices.length === 0) break;
            for (const invoice of invoices) {
              if (
                !invoice.dueAt ||
                (!invoice.tenant?.email && !invoice.tenant?.phone)
              ) {
                continue;
              }
              const offsets = reminderOffsetsDue(
                invoice.dueAt,
                setting.reminderOffsetsDays,
                now,
                setting.sendHour,
              );
              for (const offset of offsets) {
                const tenantName =
                  `${invoice.tenant.firstName} ${invoice.tenant.lastName}`.trim();
                if (setting.emailRentReminderEnabled && invoice.tenant.email) {
                  try {
                    await this.notifications.enqueue({
                      organizationId: organization.id,
                      propertyId: property.id,
                      tenantId: invoice.tenantId,
                      invoiceId: invoice.id,
                      allocationId: invoice.allocationId,
                      channel: NotificationChannel.EMAIL,
                      type: NotificationType.RENT_REMINDER,
                      idempotencyKey: notificationKey.rentReminder(
                        "EMAIL",
                        invoice.id,
                        offset,
                      ),
                      payload: {
                        recipient: invoice.tenant.email,
                        templateName: "rent-reminder",
                        params: {
                          tenantName,
                          propertyName: property.name,
                          businessName: organization.name,
                        },
                      },
                    });
                  } catch {
                    // Queue failures must not stop other channels or invoices.
                  }
                }
                if (
                  setting.whatsappRentReminderEnabled &&
                  invoice.tenant.phone
                ) {
                  try {
                    await this.notifications.enqueue({
                      organizationId: organization.id,
                      propertyId: property.id,
                      tenantId: invoice.tenantId,
                      invoiceId: invoice.id,
                      allocationId: invoice.allocationId,
                      channel: NotificationChannel.WHATSAPP,
                      type: NotificationType.RENT_REMINDER,
                      idempotencyKey: notificationKey.rentReminder(
                        "WHATSAPP",
                        invoice.id,
                        offset,
                      ),
                      payload: {
                        recipient: invoice.tenant.phone,
                        templateName: WHATSAPP_TEMPLATES.RENT_REMINDER.name,
                        params: {
                          tenantName,
                          propertyName: property.name,
                        },
                      },
                    });
                  } catch {
                    // Queue failures must not stop other channels or invoices.
                  }
                }
              }
            }
            invoiceSkip += invoices.length;
          }
        }
        propertySkip += properties.length;
      }
    }
  }

  private async preflight(log: {
    organizationId: string;
    propertyId: string | null;
    tenantId: string | null;
    invoiceId: string | null;
    allocationId: string | null;
    channel: NotificationChannel;
    type: NotificationType;
    tenant: {
      id: string;
      isActive: boolean;
      emailOptedOutAt: Date | null;
      whatsappConsentAt: Date | null;
      whatsappOptedOutAt: Date | null;
      phone: string | null;
    } | null;
    invoice: {
      id: string;
      status: InvoiceStatus;
      tenantId: string | null;
      allocationId: string | null;
    } | null;
    allocation: {
      id: string;
      status: AllocationStatus;
      tenantId: string;
    } | null;
  }): Promise<string | null> {
    if (
      log.type === NotificationType.TENANT_WELCOME ||
      log.type === NotificationType.RENT_INVOICE ||
      log.type === NotificationType.RENT_REMINDER
    ) {
      if (!log.tenant || !log.tenant.isActive) {
        return "Tenant is inactive or opted out";
      }
      if (
        log.channel === NotificationChannel.EMAIL &&
        log.tenant.emailOptedOutAt
      ) {
        return "Tenant is inactive or opted out";
      }
      if (log.channel === NotificationChannel.WHATSAPP) {
        if (log.tenant.whatsappOptedOutAt) return "whatsapp_opted_out";
        if (!log.tenant.whatsappConsentAt) return "whatsapp_consent_missing";
        if (!normalizeToE164(log.tenant.phone)) return "invalid_phone";
        if (
          log.type !== NotificationType.TENANT_WELCOME &&
          log.type !== NotificationType.RENT_REMINDER
        ) {
          return "whatsapp_template_unsupported";
        }
      }
    }
    if (
      log.type === NotificationType.RENT_INVOICE ||
      log.type === NotificationType.RENT_REMINDER
    ) {
      if (
        !log.allocation ||
        log.allocation.status !== AllocationStatus.ACTIVE ||
        log.allocation.tenantId !== log.tenantId
      ) {
        return "Allocation is not active";
      }
      if (
        !log.invoice ||
        (log.invoice.status !== InvoiceStatus.ISSUED &&
          log.invoice.status !== InvoiceStatus.PARTIALLY_PAID &&
          log.invoice.status !== InvoiceStatus.OVERDUE) ||
        log.invoice.tenantId !== log.tenantId ||
        log.invoice.allocationId !== log.allocationId
      ) {
        return "Invoice is not payable";
      }
    }
    return null;
  }

  private async processWhatsApp(
    log: {
      id: string;
      organizationId: string;
      propertyId: string | null;
      tenantId: string | null;
      invoiceId: string | null;
      allocationId: string | null;
      type: NotificationType;
      params: Prisma.JsonValue | null;
      tenant: {
        firstName: string;
        lastName: string;
        phone: string | null;
      } | null;
      invoice: {
        number: string;
        dueAt: Date | null;
      } | null;
      allocation: {
        startedAt: Date;
        bed: { name: string; room: { name: string } };
      } | null;
      property: { name: string } | null;
    },
  ): Promise<void> {
    if (!this.whatsapp || !log.tenant) {
      await this.markSkipped(log.id, "whatsapp_integration_unavailable");
      return;
    }
    let cloudSettings;
    try {
      cloudSettings = await this.integrations.getUsableWhatsAppSettings(
        log.organizationId,
      );
    } catch {
      await this.markSkipped(log.id, "whatsapp_integration_unavailable");
      return;
    }
    if (!cloudSettings) {
      await this.markSkipped(log.id, "whatsapp_integration_not_connected");
      return;
    }
    const type =
      log.type === NotificationType.TENANT_WELCOME
        ? WhatsAppTemplateType.TENANT_WELCOME
        : log.type === NotificationType.RENT_REMINDER
          ? WhatsAppTemplateType.RENT_REMINDER
          : null;
    if (!type) {
      await this.markSkipped(log.id, "whatsapp_template_unsupported");
      return;
    }
    const approvedTemplate = await this.prisma.whatsAppTemplate.findFirst({
      where: {
        organizationId: log.organizationId,
        type,
        status: WhatsAppTemplateStatus.APPROVED,
      },
    });
    const specKey: WhatsAppTemplateKey =
      log.type === NotificationType.TENANT_WELCOME
        ? "TENANT_WELCOME"
        : "RENT_REMINDER";
    const spec = WHATSAPP_TEMPLATES[specKey];
    if (
      !approvedTemplate ||
      approvedTemplate.name !== spec.name ||
      approvedTemplate.language !== spec.language
    ) {
      await this.markSkipped(log.id, "template_not_approved");
      return;
    }
    const recipient = normalizeToE164(log.tenant.phone);
    if (!recipient) {
      await this.markSkipped(log.id, "invalid_phone");
      return;
    }

    const params = this.params(log.params);
    const tenantName =
      this.text(params.tenantName) ||
      `${log.tenant.firstName} ${log.tenant.lastName}`.trim();
    const propertyName =
      this.text(params.propertyName) || log.property?.name || "Property";
    const values: Record<string, string> = {
      tenantName,
      propertyName,
    };
    if (log.type === NotificationType.TENANT_WELCOME) {
      values.roomName =
        this.text(params.roomName) || log.allocation?.bed.room.name || "Room";
      values.bedName =
        this.text(params.bedName) || log.allocation?.bed.name || "Bed";
      values.moveInDate =
        this.text(params.moveInDate) ||
        (log.allocation ? formatIstDate(log.allocation.startedAt) : "");
    } else {
      if (!log.invoice || !log.invoiceId) {
        await this.markSkipped(log.id, "Invoice is missing");
        return;
      }
      const outstanding = await this.billing.getInvoiceOutstandingPaise(
        log.organizationId,
        log.invoiceId,
      );
      values.outstandingAmount = formatRupees(outstanding);
      values.invoiceNumber = log.invoice.number;
      values.dueDate = log.invoice.dueAt
        ? formatUtcDay(log.invoice.dueAt)
        : "the stated due date";
    }
    const bodyParams = spec.paramKeys.map((key) => values[key] ?? "-");
    const sending = await this.prisma.notificationLog.update({
      where: { id: log.id },
      data: {
        status: NotificationStatus.SENDING,
        attempts: { increment: 1 },
        lastAttemptAt: new Date(),
      },
      select: { attempts: true },
    });
    try {
      const result = await this.whatsapp.sendTemplate(
        cloudSettings,
        recipient,
        spec,
        bodyParams,
      );
      const sent = await this.prisma.notificationLog.updateMany({
        where: { id: log.id, status: NotificationStatus.SENDING },
        data: {
          status: NotificationStatus.SENT,
          providerMessageId: result.messageId,
          sentAt: new Date(),
          failureCode: null,
          failureReason: null,
          skipReason: null,
        },
      });
      if (sent.count === 0) {
        await this.prisma.notificationLog.updateMany({
          where: {
            id: log.id,
            status: {
              in: [
                NotificationStatus.SENT,
                NotificationStatus.DELIVERED,
                NotificationStatus.READ,
              ],
            },
          },
          data: {
            providerMessageId: result.messageId,
            failureCode: null,
            failureReason: null,
            skipReason: null,
          },
        });
      }
    } catch (error) {
      if (error instanceof WhatsAppCloudError && !error.temporary) {
        await this.markWhatsAppFailed(
          log.id,
          error.failureCode,
          error.message,
        );
        return;
      }
      const failureCode =
        error instanceof WhatsAppCloudError
          ? error.failureCode
          : "WHATSAPP_TEMPORARY";
      const failureReason =
        error instanceof WhatsAppCloudError
          ? error.message
          : "WhatsApp delivery failed temporarily.";
      await this.markWhatsAppTemporaryFailure(
        log.id,
        sending.attempts,
        failureCode,
        failureReason,
      );
      throw error instanceof WhatsAppCloudError
        ? error
        : new Error("WhatsApp delivery failed temporarily.");
    }
  }

  private async renderMessage(
    log: {
      organizationId: string;
      propertyId: string | null;
      tenantId: string | null;
      invoiceId: string | null;
      allocationId: string | null;
      type: NotificationType;
      recipient: string;
      tenant: {
        firstName: string;
        lastName: string;
        property: { name: string } | null;
      } | null;
      property: { name: string } | null;
      invoice: {
        number: string;
        totalPaise: bigint;
        dueAt: Date | null;
      } | null;
      allocation: {
        startedAt: Date;
        expectedMoveOutDate: Date | null;
        bed: { name: string; room: { name: string } };
      } | null;
    },
    setting: {
      paymentInstructions: string | null;
    },
    params: Record<string, unknown>,
    smtp: OrgSmtpSettings,
  ) {
    if (log.type === NotificationType.TEST) {
      return {
        subject: `Test email from ${smtp.senderName}`,
        text: `This is a test email from ${smtp.senderName}.`,
        html: `<p>This is a test email from <strong>${smtp.senderName}</strong>.</p>`,
      };
    }
    const tenantName =
      this.text(params.tenantName) ||
      [log.tenant?.firstName, log.tenant?.lastName]
        .filter(Boolean)
        .join(" ")
        .trim();
    const propertyName =
      this.text(params.propertyName) ||
      log.property?.name ||
      log.tenant?.property?.name ||
      "Property";
    if (log.type === NotificationType.TENANT_WELCOME) {
      const roomName =
        this.text(params.roomName) || log.allocation?.bed.room.name || "Room";
      const bedName =
        this.text(params.bedName) || log.allocation?.bed.name || "Bed";
      const moveInDate =
        this.text(params.moveInDate) ||
        (log.allocation ? formatIstDate(log.allocation.startedAt) : "");
      const expectedMoveOutDate =
        this.text(params.expectedMoveOutDate) ||
        (log.allocation?.expectedMoveOutDate
          ? formatIstDate(log.allocation.expectedMoveOutDate)
          : null);
      return renderWelcomeEmail({
        tenantName,
        propertyName,
        roomName,
        bedName,
        moveInDate,
        expectedMoveOutDate,
        businessName: this.text(params.businessName) ?? smtp.senderName,
      });
    }
    if (!log.invoice) throw new Error("Invoice is missing");
    const outstanding = await this.billing.getInvoiceOutstandingPaise(
      log.organizationId,
      log.invoiceId!,
    );
    return renderRentEmail({
      tenantName,
      propertyName,
      invoiceNumber: log.invoice.number,
      rentAmount: formatRupees(log.invoice.totalPaise),
      outstandingAmount: formatRupees(outstanding),
      dueDate: log.invoice.dueAt
        ? formatUtcDay(log.invoice.dueAt)
        : "the stated due date",
      businessName: this.text(params.businessName) ?? smtp.senderName,
      paymentInstructions:
        setting.paymentInstructions ?? this.text(params.paymentInstructions),
      paymentLink: this.text(params.paymentLink),
    });
  }

  private settingFlag(
    type: NotificationType,
    channel: NotificationChannel,
    setting: {
      emailWelcomeEnabled: boolean;
      emailRentInvoiceEnabled: boolean;
      emailRentReminderEnabled: boolean;
      whatsappWelcomeEnabled: boolean;
      whatsappRentReminderEnabled: boolean;
    },
  ): boolean {
    if (channel === NotificationChannel.WHATSAPP) {
      if (type === NotificationType.TENANT_WELCOME) {
        return setting.whatsappWelcomeEnabled;
      }
      if (type === NotificationType.RENT_REMINDER) {
        return setting.whatsappRentReminderEnabled;
      }
      return false;
    }
    if (type === NotificationType.TENANT_WELCOME) {
      return setting.emailWelcomeEnabled;
    }
    if (type === NotificationType.RENT_INVOICE) {
      return setting.emailRentInvoiceEnabled;
    }
    if (type === NotificationType.RENT_REMINDER) {
      return setting.emailRentReminderEnabled;
    }
    return true;
  }

  private params(value: Prisma.JsonValue | null): Record<string, unknown> {
    if (!value || Array.isArray(value) || typeof value !== "object") return {};
    return value as Record<string, unknown>;
  }

  private text(value: unknown): string | null {
    return typeof value === "string" && value.trim() ? value.trim() : null;
  }

  private async markSkipped(id: string, skipReason: string): Promise<void> {
    await this.prisma.notificationLog.update({
      where: { id },
      data: {
        status: NotificationStatus.SKIPPED,
        skipReason,
        lastAttemptAt: new Date(),
      },
    });
  }

  private async markFailed(
    id: string,
    failureCode: string,
    failureReason: string,
  ): Promise<void> {
    await this.prisma.notificationLog.update({
      where: { id },
      data: {
        status: NotificationStatus.FAILED,
        failureCode,
        failureReason,
        lastAttemptAt: new Date(),
      },
    });
  }

  private async markTemporaryFailure(
    id: string,
    attempts: number,
    failureCode: string,
    failureReason: string,
  ): Promise<void> {
    await this.prisma.notificationLog.update({
      where: { id },
      data: {
        status:
          attempts >= 5 ? NotificationStatus.FAILED : NotificationStatus.QUEUED,
        failureCode: attempts >= 5 ? failureCode : null,
        failureReason: attempts >= 5 ? failureReason : null,
        lastAttemptAt: new Date(),
      },
    });
  }

  private async markWhatsAppFailed(
    id: string,
    failureCode: string,
    failureReason: string,
  ): Promise<void> {
    await this.prisma.notificationLog.updateMany({
      where: { id, status: NotificationStatus.SENDING },
      data: {
        status: NotificationStatus.FAILED,
        failureCode,
        failureReason,
        lastAttemptAt: new Date(),
      },
    });
  }

  private async markWhatsAppTemporaryFailure(
    id: string,
    attempts: number,
    failureCode: string,
    failureReason: string,
  ): Promise<void> {
    await this.prisma.notificationLog.updateMany({
      where: { id, status: NotificationStatus.SENDING },
      data: {
        status:
          attempts >= 5 ? NotificationStatus.FAILED : NotificationStatus.QUEUED,
        failureCode: attempts >= 5 ? failureCode : null,
        failureReason: attempts >= 5 ? failureReason : null,
        lastAttemptAt: new Date(),
      },
    });
  }
}
