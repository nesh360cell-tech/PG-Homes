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
} from '@nestjs/common';
import { AuthenticatedRequest } from '../auth/authenticated-request';
import { SessionAuthGuard } from '../auth/session-auth.guard';
import {
  CancelSubscriptionDto,
  CreatePlanDto,
  CreateSubscriptionDto,
  OrganizationQueryDto,
  OrganizationStatusDto,
  PlanQueryDto,
  SubscriptionQueryDto,
  UpdatePlanDto,
  UsageQueryDto,
} from './dto/super-admin.dto';
import { SuperAdminGuard } from './super-admin.guard';
import { SuperAdminService } from './super-admin.service';

@Controller('super-admin')
@UseGuards(SessionAuthGuard, SuperAdminGuard)
export class SuperAdminController {
  constructor(private readonly superAdmin: SuperAdminService) {}

  @Get('organizations')
  listOrganizations(
    @Query() query: OrganizationQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.superAdmin.listOrganizations(query, request.authUserId!);
  }

  @Get('organizations/:organizationId')
  getOrganization(
    @Param('organizationId') organizationId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.superAdmin.getOrganization(
      organizationId,
      request.authUserId!,
    );
  }

  @Patch('organizations/:organizationId/status')
  updateOrganizationStatus(
    @Param('organizationId') organizationId: string,
    @Body() input: OrganizationStatusDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.superAdmin.updateOrganizationStatus(
      organizationId,
      input,
      request.authUserId!,
    );
  }

  @Get('plans')
  listPlans(
    @Query() query: PlanQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.superAdmin.listPlans(query, request.authUserId!);
  }

  @Post('plans')
  createPlan(
    @Body() input: CreatePlanDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.superAdmin.createPlan(input, request.authUserId!);
  }

  @Patch('plans/:planId')
  updatePlan(
    @Param('planId') planId: string,
    @Body() input: UpdatePlanDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.superAdmin.updatePlan(
      planId,
      input,
      request.authUserId!,
    );
  }

  @Get('subscriptions')
  listSubscriptions(
    @Query() query: SubscriptionQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.superAdmin.listSubscriptions(query, request.authUserId!);
  }

  @Post('subscriptions')
  createSubscription(
    @Body() input: CreateSubscriptionDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.superAdmin.createSubscription(
      input,
      request.authUserId!,
    );
  }

  @Post('subscriptions/:subscriptionId/cancel')
  cancelSubscription(
    @Param('subscriptionId') subscriptionId: string,
    @Body() input: CancelSubscriptionDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.superAdmin.cancelSubscription(
      subscriptionId,
      input,
      request.authUserId!,
    );
  }

  @Get('usage')
  usage(
    @Query() query: UsageQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.superAdmin.usage(query, request.authUserId!);
  }
}
