import { HttpStatus, Injectable } from "@nestjs/common";
import { AppErrorCode } from "../../common/app-error-codes";
import { AppException } from "../../common/app-exception";
import {
  IntegrationStatus,
  NotificationChannel,
  Prisma,
  WhatsAppTemplateStatus,
  WhatsAppTemplateType,
} from "../../prisma/generated-prisma";
import { PrismaService } from "../../prisma/prisma.service";
import {
  TenantContextService,
  TenantContextValue,
} from "../../tenant/tenant-context.service";
import {
  SaveEmailIntegrationDto,
  SaveWhatsAppIntegrationDto,
  TestEmailIntegrationDto,
} from "../dto/integrations.dto";
import { SecretBoxService } from "../crypto/secret-box.service";
import {
  OrgMailDeliveryError,
  OrgMailerService,
  OrgSmtpSettings,
} from "../email/org-mailer.service";
import {
  SmtpHostRejectedError,
  resolvePublicSmtpHost,
} from "../email/smtp-host-guard";
import {
  WHATSAPP_TEMPLATES,
  WhatsAppTemplateKey,
} from "../domain/whatsapp-templates";
import {
  WhatsAppCloudClient,
  WhatsAppCloudError,
  WhatsAppCloudSettings,
} from "../whatsapp/whatsapp-cloud.client";

const TEST_COOLDOWN_MS = 15_000;

interface EmailConfig {
  host: string;
  port: number;
  secure: boolean;
  username?: string;
}

interface WhatsAppConfig {
  wabaId: string;
  phoneNumberId: string;
  apiVersion: string;
}

function readEmailConfig(value: unknown): EmailConfig | null {
  if (!value || typeof value !== "object") return null;
  const v = value as Record<string, unknown>;
  if (typeof v.host !== "string" || typeof v.port !== "number") return null;
  return {
    host: v.host,
    port: v.port,
    secure: v.secure === true,
    username: typeof v.username === "string" ? v.username : undefined,
  };
}

function readWhatsAppConfig(value: unknown): WhatsAppConfig | null {
  if (!value || typeof value !== "object") return null;
  const config = value as Record<string, unknown>;
  if (
    typeof config.wabaId !== "string" ||
    typeof config.phoneNumberId !== "string"
  ) {
    return null;
  }
  return {
    wabaId: config.wabaId,
    phoneNumberId: config.phoneNumberId,
    apiVersion:
      typeof config.apiVersion === "string" ? config.apiVersion : "v21.0",
  };
}

type IntegrationRow = {
  id: string;
  channel: NotificationChannel;
  status: IntegrationStatus;
  displayName: string | null;
  fromAddress: string | null;
  config: unknown;
  secretsEncrypted: string | null;
  lastVerifiedAt: Date | null;
  lastTestAt: Date | null;
  lastError: string | null;
  updatedAt: Date;
};

@Injectable()
export class IntegrationsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly tenantContext: TenantContextService,
    private readonly secrets: SecretBoxService,
    private readonly mailer: OrgMailerService,
    private readonly whatsapp: WhatsAppCloudClient,
  ) {}

  async getStatus() {
    const context = this.requireTenant();
    const [rows, templates] = await Promise.all([
      this.prisma.organizationIntegration.findMany({
        where: { organizationId: context.organizationId },
      }),
      this.prisma.whatsAppTemplate.findMany({
        where: { organizationId: context.organizationId },
        select: {
          type: true,
          name: true,
          status: true,
          rejectionReason: true,
          lastSyncedAt: true,
        },
      }),
    ]);
    const byChannel = new Map(rows.map((row) => [row.channel, row]));
    return {
      encryptionConfigured: this.secrets.isConfigured(),
      email: this.view(NotificationChannel.EMAIL, byChannel.get("EMAIL")),
      whatsapp: {
        ...this.view(
          NotificationChannel.WHATSAPP,
          byChannel.get("WHATSAPP"),
        ),
        templates,
      },
    };
  }

  async saveEmail(input: SaveEmailIntegrationDto, actorUserId: string) {
    const context = this.requireTenant();
    this.requireEncryption();
    await this.assertHostAllowed(input.host);

    const existing = await this.prisma.organizationIntegration.findUnique({
      where: {
        organizationId_channel: {
          organizationId: context.organizationId,
          channel: NotificationChannel.EMAIL,
        },
      },
    });

    const aad = this.aad(context.organizationId, NotificationChannel.EMAIL);
    let secretsEncrypted: string | null = null;
    if (input.password) {
      secretsEncrypted = this.secrets.encrypt(
        JSON.stringify({ password: input.password }),
        aad,
      );
    } else if (input.username) {
      if (!existing?.secretsEncrypted) {
        throw this.invalid("A password is required when a username is set");
      }
      secretsEncrypted = existing.secretsEncrypted;
    }

    const config: Prisma.InputJsonValue = {
      host: input.host,
      port: input.port,
      secure: input.secure,
      ...(input.username ? { username: input.username } : {}),
    };
    const data = {
      status: IntegrationStatus.PENDING_VERIFICATION,
      displayName: input.senderName,
      fromAddress: input.fromEmail,
      config,
      secretsEncrypted,
      secretsKeyVersion: secretsEncrypted ? this.secrets.keyVersion : null,
      lastError: null,
      lastVerifiedAt: null,
      connectedByUserId: actorUserId,
    };
    const row = await this.prisma.organizationIntegration.upsert({
      where: {
        organizationId_channel: {
          organizationId: context.organizationId,
          channel: NotificationChannel.EMAIL,
        },
      },
      create: {
        organizationId: context.organizationId,
        channel: NotificationChannel.EMAIL,
        ...data,
      },
      update: data,
    });
    await this.audit(
      context,
      actorUserId,
      "integration.email.configured",
      row.id,
      {
        host: input.host,
        port: input.port,
        secure: input.secure,
        fromEmail: input.fromEmail,
        passwordChanged: Boolean(input.password),
      },
    );
    return this.view(NotificationChannel.EMAIL, row);
  }

  async testEmail(input: TestEmailIntegrationDto, actorUserId: string) {
    const context = this.requireTenant();
    this.requireEncryption();
    const row = await this.prisma.organizationIntegration.findUnique({
      where: {
        organizationId_channel: {
          organizationId: context.organizationId,
          channel: NotificationChannel.EMAIL,
        },
      },
    });
    const config = readEmailConfig(row?.config);
    if (
      !row ||
      !config ||
      !row.fromAddress ||
      !row.displayName ||
      row.status === IntegrationStatus.DISCONNECTED ||
      row.status === IntegrationStatus.NOT_CONFIGURED
    ) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.INTEGRATION_NOT_CONFIGURED,
        "Configure the business email before sending a test",
      );
    }
    const now = new Date();
    if (
      row.lastTestAt &&
      now.getTime() - row.lastTestAt.getTime() < TEST_COOLDOWN_MS
    ) {
      throw new AppException(
        HttpStatus.TOO_MANY_REQUESTS,
        AppErrorCode.TOO_MANY_REQUESTS,
        "Please wait a few seconds before sending another test email",
      );
    }
    // Claim the cooldown slot first so parallel clicks cannot both send.
    const claimed = await this.prisma.organizationIntegration.updateMany({
      where: { id: row.id, lastTestAt: row.lastTestAt },
      data: { lastTestAt: now },
    });
    if (claimed.count !== 1) {
      throw new AppException(
        HttpStatus.TOO_MANY_REQUESTS,
        AppErrorCode.TOO_MANY_REQUESTS,
        "A test email is already being sent",
      );
    }

    const recipient = input.to ?? (await this.actorEmail(actorUserId));
    const settings = this.smtpSettings(context.organizationId, row, config);
    let ok = false;
    let message = "Test email sent. Check the inbox to confirm delivery.";
    try {
      await this.mailer.send(settings, {
        to: recipient,
        subject: `Test email from ${settings.senderName}`,
        text: `This is a test email from ${settings.senderName}. Your business email is connected.`,
        html: `<p>This is a test email from <strong>${escapeHtml(settings.senderName)}</strong>.</p><p>Your business email is connected.</p>`,
      });
      ok = true;
    } catch (error) {
      message =
        error instanceof OrgMailDeliveryError ||
        error instanceof SmtpHostRejectedError
          ? error.message
          : "The test email could not be sent.";
    }

    const updated = await this.prisma.organizationIntegration.update({
      where: { id: row.id },
      data: ok
        ? {
            status: IntegrationStatus.CONNECTED,
            lastVerifiedAt: new Date(),
            lastError: null,
          }
        : { status: IntegrationStatus.ERROR, lastError: message },
    });
    await this.audit(context, actorUserId, "integration.email.tested", row.id, {
      ok,
      recipient,
    });
    return {
      ok,
      message,
      integration: this.view(NotificationChannel.EMAIL, updated),
    };
  }

  async disconnectEmail(actorUserId: string) {
    const context = this.requireTenant();
    const existing = await this.prisma.organizationIntegration.findUnique({
      where: {
        organizationId_channel: {
          organizationId: context.organizationId,
          channel: NotificationChannel.EMAIL,
        },
      },
    });
    if (!existing) {
      return this.view(NotificationChannel.EMAIL, undefined);
    }
    const row = await this.prisma.organizationIntegration.update({
      where: { id: existing.id },
      data: {
        status: IntegrationStatus.DISCONNECTED,
        secretsEncrypted: null,
        secretsKeyVersion: null,
        lastError: null,
      },
    });
    await this.audit(
      context,
      actorUserId,
      "integration.email.disconnected",
      row.id,
      {},
    );
    return this.view(NotificationChannel.EMAIL, row);
  }

  async saveWhatsApp(
    input: SaveWhatsAppIntegrationDto,
    actorUserId: string,
  ) {
    const context = this.requireTenant();
    this.requireEncryption();
    const existing = await this.prisma.organizationIntegration.findUnique({
      where: {
        organizationId_channel: {
          organizationId: context.organizationId,
          channel: NotificationChannel.WHATSAPP,
        },
      },
    });
    let secretsEncrypted = existing?.secretsEncrypted ?? null;
    if (input.accessToken) {
      secretsEncrypted = this.secrets.encrypt(
        JSON.stringify({ accessToken: input.accessToken }),
        this.aad(context.organizationId, NotificationChannel.WHATSAPP),
      );
    } else if (!secretsEncrypted) {
      throw this.invalid("A WhatsApp access token is required");
    }

    const data = {
      status: IntegrationStatus.PENDING_VERIFICATION,
      displayName: null,
      fromAddress: null,
      config: {
        wabaId: input.wabaId,
        phoneNumberId: input.phoneNumberId,
        apiVersion: input.apiVersion,
      } satisfies Prisma.InputJsonObject,
      secretsEncrypted,
      secretsKeyVersion: this.secrets.keyVersion,
      lastError: null,
      lastVerifiedAt: null,
      connectedByUserId: actorUserId,
    };
    const row = await this.prisma.organizationIntegration.upsert({
      where: {
        organizationId_channel: {
          organizationId: context.organizationId,
          channel: NotificationChannel.WHATSAPP,
        },
      },
      create: {
        organizationId: context.organizationId,
        channel: NotificationChannel.WHATSAPP,
        ...data,
      },
      update: data,
    });
    await this.audit(
      context,
      actorUserId,
      "integration.whatsapp.configured",
      row.id,
      {
        wabaId: input.wabaId,
        phoneNumberId: input.phoneNumberId,
        apiVersion: input.apiVersion,
        tokenChanged: Boolean(input.accessToken),
      },
    );
    return this.view(NotificationChannel.WHATSAPP, row);
  }

  async testWhatsApp(actorUserId: string) {
    const context = this.requireTenant();
    this.requireEncryption();
    const row = await this.prisma.organizationIntegration.findUnique({
      where: {
        organizationId_channel: {
          organizationId: context.organizationId,
          channel: NotificationChannel.WHATSAPP,
        },
      },
    });
    const settings = row
      ? this.whatsAppSettings(context.organizationId, row)
      : null;
    if (!row || !settings) {
      throw this.invalid("Configure the WhatsApp Cloud API before verifying it");
    }

    try {
      const phone = await this.whatsapp.getPhoneNumber(settings);
      const updated = await this.prisma.organizationIntegration.update({
        where: { id: row.id },
        data: {
          status: IntegrationStatus.CONNECTED,
          displayName: phone.verified_name ?? null,
          fromAddress: phone.display_phone_number ?? null,
          lastVerifiedAt: new Date(),
          lastTestAt: new Date(),
          lastError: null,
        },
      });
      await this.audit(
        context,
        actorUserId,
        "integration.whatsapp.tested",
        row.id,
        { ok: true, recipientValidated: true },
      );
      return {
        ok: true,
        message:
          "WhatsApp Cloud API credentials verified. No message was sent.",
        integration: this.view(NotificationChannel.WHATSAPP, updated),
      };
    } catch (error) {
      const message =
        error instanceof WhatsAppCloudError
          ? error.message
          : "Meta WhatsApp Cloud API could not verify the credentials.";
      const updated = await this.prisma.organizationIntegration.update({
        where: { id: row.id },
        data: {
          status: IntegrationStatus.ERROR,
          lastTestAt: new Date(),
          lastError: message,
        },
      });
      await this.audit(
        context,
        actorUserId,
        "integration.whatsapp.tested",
        row.id,
        {
          ok: false,
          failureCode:
            error instanceof WhatsAppCloudError
              ? error.failureCode
              : "META_VERIFY_FAILED",
        },
      );
      return {
        ok: false,
        message,
        integration: this.view(NotificationChannel.WHATSAPP, updated),
      };
    }
  }

  async disconnectWhatsApp(actorUserId: string) {
    const context = this.requireTenant();
    const existing = await this.prisma.organizationIntegration.findUnique({
      where: {
        organizationId_channel: {
          organizationId: context.organizationId,
          channel: NotificationChannel.WHATSAPP,
        },
      },
    });
    if (!existing) {
      return this.view(NotificationChannel.WHATSAPP, undefined);
    }
    const row = await this.prisma.organizationIntegration.update({
      where: { id: existing.id },
      data: {
        status: IntegrationStatus.DISCONNECTED,
        secretsEncrypted: null,
        secretsKeyVersion: null,
        lastError: null,
      },
    });
    await this.audit(
      context,
      actorUserId,
      "integration.whatsapp.disconnected",
      row.id,
      {},
    );
    return this.view(NotificationChannel.WHATSAPP, row);
  }

  async submitWhatsAppTemplates(actorUserId: string) {
    const context = this.requireTenant();
    const settings = await this.requireCurrentWhatsAppSettings(
      context.organizationId,
    );
    const results = [];
    for (const [type, spec] of Object.entries(WHATSAPP_TEMPLATES) as [
      WhatsAppTemplateKey,
      (typeof WHATSAPP_TEMPLATES)[WhatsAppTemplateKey],
    ][]) {
      let metaTemplateId: string | null = null;
      let status: WhatsAppTemplateStatus = WhatsAppTemplateStatus.PENDING;
      let rejectionReason: string | null = null;
      let alreadyExists = false;
      try {
        const result = await this.whatsapp.submitTemplate(settings, spec);
        metaTemplateId = result.id ?? null;
      } catch (error) {
        if (!this.whatsapp.isAlreadyExists(error)) {
          throw this.integrationError(error);
        }
        alreadyExists = true;
        const remote = (
          await this.whatsapp.getTemplates(settings, spec.name)
        ).find(
          (template) =>
            template.name === spec.name && template.language === spec.language,
        );
        if (remote) {
          status = this.templateStatus(remote.status);
          metaTemplateId = remote.id ?? null;
          rejectionReason = remote.rejected_reason ?? null;
        }
      }
      const template = await this.upsertTemplate(
        context.organizationId,
        type,
        spec.name,
        spec.language,
        spec.category,
        status,
        metaTemplateId,
        rejectionReason,
      );
      await this.audit(
        context,
        actorUserId,
        "integration.whatsapp.template.submitted",
        template.id,
        { type, name: spec.name, alreadyExists, status },
      );
      results.push(template);
    }
    return results;
  }

  async syncWhatsAppTemplates(actorUserId: string) {
    const context = this.requireTenant();
    const settings = await this.requireCurrentWhatsAppSettings(
      context.organizationId,
    );
    const results = [];
    for (const [type, spec] of Object.entries(WHATSAPP_TEMPLATES) as [
      WhatsAppTemplateKey,
      (typeof WHATSAPP_TEMPLATES)[WhatsAppTemplateKey],
    ][]) {
      let status: WhatsAppTemplateStatus = WhatsAppTemplateStatus.DRAFT;
      let metaTemplateId: string | null = null;
      let rejectionReason: string | null = null;
      try {
        const remote = (
          await this.whatsapp.getTemplates(settings, spec.name)
        ).find(
          (template) =>
            template.name === spec.name && template.language === spec.language,
        );
        if (remote) {
          status = this.templateStatus(remote.status);
          metaTemplateId = remote.id ?? null;
          rejectionReason = remote.rejected_reason ?? null;
        }
      } catch (error) {
        throw this.integrationError(error);
      }
      const template = await this.upsertTemplate(
        context.organizationId,
        type,
        spec.name,
        spec.language,
        spec.category,
        status,
        metaTemplateId,
        rejectionReason,
      );
      await this.audit(
        context,
        actorUserId,
        "integration.whatsapp.template.synced",
        template.id,
        { type, name: spec.name, status },
      );
      results.push(template);
    }
    return results;
  }

  /** Used by later notification workers. Returns null unless the channel is usable. */
  async getUsableEmailSettings(
    organizationId: string,
  ): Promise<OrgSmtpSettings | null> {
    const row = await this.prisma.organizationIntegration.findUnique({
      where: {
        organizationId_channel: {
          organizationId,
          channel: NotificationChannel.EMAIL,
        },
      },
    });
    const config = readEmailConfig(row?.config);
    if (
      !row ||
      !config ||
      row.status !== IntegrationStatus.CONNECTED ||
      !row.fromAddress ||
      !row.displayName
    ) {
      return null;
    }
    return this.smtpSettings(organizationId, row, config);
  }

  async getUsableWhatsAppSettings(
    organizationId: string,
  ): Promise<WhatsAppCloudSettings | null> {
    const row = await this.prisma.organizationIntegration.findUnique({
      where: {
        organizationId_channel: {
          organizationId,
          channel: NotificationChannel.WHATSAPP,
        },
      },
    });
    if (!row || row.status !== IntegrationStatus.CONNECTED) return null;
    return this.whatsAppSettings(organizationId, row);
  }

  private smtpSettings(
    organizationId: string,
    row: {
      fromAddress: string | null;
      displayName: string | null;
      secretsEncrypted: string | null;
    },
    config: EmailConfig,
  ): OrgSmtpSettings {
    let password: string | undefined;
    if (row.secretsEncrypted) {
      const parsed = JSON.parse(
        this.secrets.decrypt(
          row.secretsEncrypted,
          this.aad(organizationId, NotificationChannel.EMAIL),
        ),
      ) as { password?: string };
      password = parsed.password;
    }
    return {
      host: config.host,
      port: config.port,
      secure: config.secure,
      username: config.username,
      password,
      fromEmail: row.fromAddress ?? "",
      senderName: row.displayName ?? "",
    };
  }

  /** Public view only: never includes the password or any ciphertext. */
  private view(channel: NotificationChannel, row: IntegrationRow | undefined) {
    let config: Record<string, unknown> | null = null;
    if (channel === NotificationChannel.WHATSAPP) {
      const whatsAppConfig = readWhatsAppConfig(row?.config);
      if (whatsAppConfig) {
        config = {
          wabaId: whatsAppConfig.wabaId,
          phoneNumberId: whatsAppConfig.phoneNumberId,
          apiVersion: whatsAppConfig.apiVersion,
        };
      }
    } else {
      const emailConfig = readEmailConfig(row?.config);
      if (emailConfig) {
        config = {
          host: emailConfig.host,
          port: emailConfig.port,
          secure: emailConfig.secure,
          username: emailConfig.username ?? null,
        };
      }
    }
    return {
      channel,
      status: row?.status ?? IntegrationStatus.NOT_CONFIGURED,
      displayName: row?.displayName ?? null,
      fromAddress: row?.fromAddress ?? null,
      config,
      ...(channel === NotificationChannel.WHATSAPP
        ? { hasAccessToken: Boolean(row?.secretsEncrypted) }
        : { hasPassword: Boolean(row?.secretsEncrypted) }),
      lastVerifiedAt: row?.lastVerifiedAt ?? null,
      lastTestAt: row?.lastTestAt ?? null,
      lastError: row?.lastError ?? null,
      updatedAt: row?.updatedAt ?? null,
    };
  }

  private async actorEmail(userId: string): Promise<string> {
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      select: { email: true },
    });
    if (!user) throw this.invalid("Could not determine the test recipient");
    return user.email;
  }

  private async assertHostAllowed(host: string): Promise<void> {
    try {
      await resolvePublicSmtpHost(host, {
        allowPrivate: process.env.COMMUNICATIONS_ALLOW_PRIVATE_SMTP === "true",
      });
    } catch (error) {
      if (error instanceof SmtpHostRejectedError) {
        throw this.invalid(error.message);
      }
      throw error;
    }
  }

  private whatsAppSettings(
    organizationId: string,
    row: {
      config: unknown;
      secretsEncrypted: string | null;
    },
  ): WhatsAppCloudSettings | null {
    const config = readWhatsAppConfig(row.config);
    if (!config || !row.secretsEncrypted) return null;
    const parsed = JSON.parse(
      this.secrets.decrypt(
        row.secretsEncrypted,
        this.aad(organizationId, NotificationChannel.WHATSAPP),
      ),
    ) as { accessToken?: unknown };
    if (typeof parsed.accessToken !== "string" || !parsed.accessToken) {
      return null;
    }
    return { ...config, accessToken: parsed.accessToken };
  }

  private async requireCurrentWhatsAppSettings(
    organizationId: string,
  ): Promise<WhatsAppCloudSettings> {
    const settings = await this.getUsableWhatsAppSettings(organizationId);
    if (!settings) {
      throw new AppException(
        HttpStatus.BAD_REQUEST,
        AppErrorCode.INTEGRATION_NOT_CONFIGURED,
        "Connect and verify the WhatsApp Cloud API first",
      );
    }
    return settings;
  }

  private async upsertTemplate(
    organizationId: string,
    type: WhatsAppTemplateType,
    name: string,
    language: string,
    category: string,
    status: WhatsAppTemplateStatus,
    metaTemplateId: string | null,
    rejectionReason: string | null,
  ) {
    const data = {
      name,
      language,
      category,
      status,
      metaTemplateId,
      rejectionReason,
      lastSyncedAt: new Date(),
    };
    return this.prisma.whatsAppTemplate.upsert({
      where: {
        organizationId_type: { organizationId, type },
      },
      create: { organizationId, type, ...data },
      update: data,
    });
  }

  private templateStatus(value: string | undefined): WhatsAppTemplateStatus {
    switch (value?.toUpperCase()) {
      case "APPROVED":
        return WhatsAppTemplateStatus.APPROVED;
      case "PENDING":
      case "IN_APPEAL":
        return WhatsAppTemplateStatus.PENDING;
      case "REJECTED":
        return WhatsAppTemplateStatus.REJECTED;
      case "PAUSED":
        return WhatsAppTemplateStatus.PAUSED;
      case "DISABLED":
        return WhatsAppTemplateStatus.DISABLED;
      default:
        return WhatsAppTemplateStatus.DRAFT;
    }
  }

  private integrationError(error: unknown): AppException {
    if (error instanceof WhatsAppCloudError) {
      return new AppException(
        error.temporary
          ? HttpStatus.SERVICE_UNAVAILABLE
          : HttpStatus.BAD_REQUEST,
        error.temporary
          ? AppErrorCode.INTEGRATION_UNAVAILABLE
          : AppErrorCode.VALIDATION_FAILED,
        error.message,
      );
    }
    return new AppException(
      HttpStatus.SERVICE_UNAVAILABLE,
      AppErrorCode.INTEGRATION_UNAVAILABLE,
      "Meta WhatsApp Cloud API is temporarily unavailable.",
    );
  }

  private requireEncryption(): void {
    if (!this.secrets.isConfigured()) {
      throw new AppException(
        HttpStatus.SERVICE_UNAVAILABLE,
        AppErrorCode.INTEGRATION_UNAVAILABLE,
        "Secure credential storage is not configured on the server",
      );
    }
  }

  private async audit(
    context: TenantContextValue,
    actorUserId: string,
    action: string,
    entityId: string,
    metadata: Prisma.InputJsonValue,
  ): Promise<void> {
    await this.prisma.auditEvent.create({
      data: {
        organizationId: context.organizationId,
        actorUserId,
        action,
        entityType: "OrganizationIntegration",
        entityId,
        metadata,
      },
    });
  }

  private aad(organizationId: string, channel: NotificationChannel): string {
    return `${organizationId}:${channel}`;
  }

  private requireTenant(): TenantContextValue {
    const context = this.tenantContext.current();
    if (!context) {
      throw new AppException(
        HttpStatus.NOT_FOUND,
        AppErrorCode.NOT_FOUND,
        "Resource not found",
      );
    }
    return context;
  }

  private invalid(message: string): AppException {
    return new AppException(
      HttpStatus.BAD_REQUEST,
      AppErrorCode.VALIDATION_FAILED,
      message,
    );
  }
}

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}
