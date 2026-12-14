import {
  Body,
  Controller,
  Get,
  Param,
  Patch,
  Post,
  Query,
  Req,
  UseGuards,
} from "@nestjs/common";
import { SessionAuthGuard } from "../auth/session-auth.guard";
import { AuthenticatedRequest } from "../auth/authenticated-request";
import {
  CreateTenantDto,
  CommunicationPreferencesDto,
  InviteResidentDto,
  PaymentReminderDto,
  TenantListQueryDto,
  UpdateTenantDto,
} from "./dto/tenant.dto";
import { TenantService } from "./tenant.service";

@Controller("tenants")
@UseGuards(SessionAuthGuard)
export class TenantController {
  constructor(private readonly tenants: TenantService) {}

  @Get()
  list(@Query() query: TenantListQueryDto) {
    return this.tenants.list(query);
  }

  @Get("me")
  getMyProfile(@Req() request: AuthenticatedRequest) {
    return this.tenants.getMyProfile(request.authUserId!);
  }

  @Post()
  create(@Body() input: CreateTenantDto, @Req() request: AuthenticatedRequest) {
    return this.tenants.create(input, request.authUserId!);
  }

  @Get(":tenantId")
  get(
    @Param("tenantId") tenantId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.tenants.get(tenantId, request.authUserId!);
  }

  @Post(":tenantId/payment-reminder")
  sendPaymentReminder(
    @Param("tenantId") tenantId: string,
    @Body() input: PaymentReminderDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.tenants.sendPaymentReminder(
      tenantId,
      input,
      request.authUserId!,
    );
  }

  @Patch(":tenantId")
  update(
    @Param("tenantId") tenantId: string,
    @Body() input: UpdateTenantDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.tenants.update(tenantId, input, request.authUserId!);
  }

  @Patch(":tenantId/communication-preferences")
  updateCommunicationPreferences(
    @Param("tenantId") tenantId: string,
    @Body() input: CommunicationPreferencesDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.tenants.updateCommunicationPreferences(
      tenantId,
      input,
      request.authUserId!,
    );
  }

  @Post(":tenantId/id-proof/open")
  openGovernmentIdDocument(
    @Param("tenantId") tenantId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.tenants.openGovernmentIdDocument(tenantId, request.authUserId!);
  }

  @Post(":tenantId/resident-invitation")
  inviteResident(
    @Param("tenantId") tenantId: string,
    @Body() input: InviteResidentDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.tenants.inviteResident(
      tenantId,
      input.reason,
      request.authUserId!,
    );
  }
}
