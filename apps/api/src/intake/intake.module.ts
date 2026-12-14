import { Module } from "@nestjs/common";
import { BullModule } from "@nestjs/bullmq";
import { AuthModule } from "../auth/auth.module";
import { AllocationModule } from "../allocation/allocation.module";
import { CommunicationsModule } from "../communications/communications.module";
import { AuthorizationModule } from "../authorization/authorization.module";
import {
  IntakeController,
  IntakeWorkspaceController,
} from "./intake.controller";
import { GoogleSheetsService } from "./google-sheets.service";
import {
  IntakeNotificationProcessor,
  IntakeProcessor,
  IntakeScheduler,
} from "./intake.scheduler";
import {
  INTAKE_NOTIFICATION_QUEUE,
  SHEET_INTAKE_QUEUE,
} from "./intake.constants";
import { IntakeService } from "./intake.service";

@Module({
  imports: [
    AuthModule,
    AuthorizationModule,
    AllocationModule,
    CommunicationsModule,
    BullModule.registerQueue({ name: SHEET_INTAKE_QUEUE }),
    BullModule.registerQueue({ name: INTAKE_NOTIFICATION_QUEUE }),
  ],
  controllers: [IntakeController, IntakeWorkspaceController],
  providers: [
    GoogleSheetsService,
    IntakeService,
    IntakeProcessor,
    IntakeNotificationProcessor,
    IntakeScheduler,
  ],
})
export class IntakeModule {}
