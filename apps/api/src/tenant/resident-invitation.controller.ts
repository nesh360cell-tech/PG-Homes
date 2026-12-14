import { Body, Controller, Post, UseGuards } from '@nestjs/common';
import { AuthRateLimitGuard } from '../auth/auth-rate-limit.guard';
import { AcceptResidentInvitationDto } from './dto/tenant.dto';
import { TenantService } from './tenant.service';

@Controller('resident-invitations')
export class ResidentInvitationController {
  constructor(private readonly tenants: TenantService) {}

  @Post('accept')
  @UseGuards(AuthRateLimitGuard)
  accept(@Body() input: AcceptResidentInvitationDto) {
    return this.tenants.acceptResidentInvitation(input);
  }
}
