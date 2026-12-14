import { forwardRef, Module } from "@nestjs/common";
import { BullModule } from "@nestjs/bullmq";
import { BillingModule } from "../billing/billing.module";
import { COMMUNICATIONS_QUEUE } from "./communications.constants";
import { CommunicationsProcessor } from "./communications.processor";
import { CommunicationsScheduler } from "./communications.scheduler";
import { SecretBoxService } from "./crypto/secret-box.service";
import { OrgMailerService } from "./email/org-mailer.service";
import { IntegrationsController } from "./integrations/integrations.controller";
import { IntegrationsService } from "./integrations/integrations.service";
import { NotificationLogController } from "./logs/notification-log.controller";
import { NotificationLogService } from "./logs/notification-log.service";
import { NotificationsService } from "./notifications.service";
import { NotificationSettingsController } from "./settings/notification-settings.controller";
import { NotificationSettingsService } from "./settings/notification-settings.service";
import { WhatsAppCloudClient } from "./whatsapp/whatsapp-cloud.client";
import { WhatsAppWebhookController } from "./whatsapp/whatsapp-webhook.controller";
import { WhatsAppWebhookRateLimitGuard } from "./whatsapp/whatsapp-webhook-rate-limit.guard";
import { WhatsAppWebhookService } from "./whatsapp/whatsapp-webhook.service";

@Module({
  imports: [
    forwardRef(() => BillingModule),
    BullModule.registerQueue({ name: COMMUNICATIONS_QUEUE }),
  ],
  controllers: [
    IntegrationsController,
    NotificationSettingsController,
    NotificationLogController,
    WhatsAppWebhookController,
  ],
  providers: [
    SecretBoxService,
    OrgMailerService,
    WhatsAppCloudClient,
    WhatsAppWebhookService,
    WhatsAppWebhookRateLimitGuard,
    IntegrationsService,
    NotificationSettingsService,
    NotificationLogService,
    NotificationsService,
    CommunicationsProcessor,
    CommunicationsScheduler,
  ],
  exports: [
    SecretBoxService,
    OrgMailerService,
    IntegrationsService,
    NotificationSettingsService,
    NotificationsService,
  ],
})
export class CommunicationsModule {}
