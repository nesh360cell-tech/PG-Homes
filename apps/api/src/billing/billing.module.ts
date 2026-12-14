import { forwardRef, Module } from "@nestjs/common";
import { BullModule } from "@nestjs/bullmq";
import {
  BillingController,
  RazorpayWebhookController,
} from "./billing.controller";
import {
  BillingScheduler,
  RENT_INVOICE_QUEUE,
  RentInvoiceProcessor,
} from "./billing.scheduler";
import { BillingService } from "./billing.service";
import { RazorpayAdapter } from "./razorpay.adapter";
import { CommunicationsModule } from "../communications/communications.module";

function redisConnection() {
  const url = new URL(process.env.REDIS_URL ?? "redis://localhost:6379");
  const pathnameDatabase = Number(url.pathname.replace("/", ""));
  return {
    host: url.hostname,
    port: Number(url.port || 6379),
    ...(url.username ? { username: decodeURIComponent(url.username) } : {}),
    ...(url.password ? { password: decodeURIComponent(url.password) } : {}),
    ...(Number.isInteger(pathnameDatabase) && pathnameDatabase >= 0
      ? { db: pathnameDatabase }
      : {}),
    ...(url.protocol === "rediss:" ? { tls: {} } : {}),
    maxRetriesPerRequest: null as null,
  };
}

@Module({
  imports: [
    BullModule.forRoot({ connection: redisConnection() }),
    BullModule.registerQueue({ name: RENT_INVOICE_QUEUE }),
    forwardRef(() => CommunicationsModule),
  ],
  controllers: [BillingController, RazorpayWebhookController],
  providers: [
    BillingService,
    RazorpayAdapter,
    RentInvoiceProcessor,
    BillingScheduler,
  ],
  exports: [BillingService],
})
export class BillingModule {}
