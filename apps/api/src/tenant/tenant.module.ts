import { Module } from "@nestjs/common";
import { AuthModule } from "../auth/auth.module";
import { AuthorizationModule } from "../authorization/authorization.module";
import { CommunicationsModule } from "../communications/communications.module";
import { ResidentInvitationController } from "./resident-invitation.controller";
import { TenantController } from "./tenant.controller";
import { TenantService } from "./tenant.service";

@Module({
  imports: [AuthModule, AuthorizationModule, CommunicationsModule],
  controllers: [TenantController, ResidentInvitationController],
  providers: [TenantService],
})
export class TenantModule {}
