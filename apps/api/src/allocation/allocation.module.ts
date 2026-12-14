import { Module } from "@nestjs/common";
import { AuthorizationModule } from "../authorization/authorization.module";
import { BillingModule } from "../billing/billing.module";
import { CommunicationsModule } from "../communications/communications.module";
import { AllocationController } from "./allocation.controller";
import { AllocationService } from "./allocation.service";

@Module({
  imports: [AuthorizationModule, BillingModule, CommunicationsModule],
  controllers: [AllocationController],
  providers: [AllocationService],
  exports: [AllocationService],
})
export class AllocationModule {}
