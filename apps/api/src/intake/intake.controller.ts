import {
  Body,
  Controller,
  Get,
  Param,
  Post,
  Query,
  Req,
} from '@nestjs/common';
import { AuthenticatedRequest } from '../auth/authenticated-request';
import { RequirePermission } from '../authorization/require-permission.decorator';
import {
  ApproveIntakeRequestDto,
  IntakeRequestListQueryDto,
  RejectIntakeRequestDto,
} from './dto/intake-request.dto';
import {
  ConvertLeadToTenantDto,
  IntakeWorkspaceQueryDto,
} from './dto/intake-workspace.dto';
import { IntakeService } from './intake.service';

@Controller('properties/:propertyId/intake-requests')
export class IntakeController {
  constructor(private readonly intake: IntakeService) {}

  @Get()
  @RequirePermission('intake.read', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  list(
    @Param('propertyId') propertyId: string,
    @Query() query: IntakeRequestListQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.intake.list(propertyId, query, request.authUserId!);
  }

  @Get(':intakeRequestId')
  @RequirePermission('intake.read', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  get(
    @Param('propertyId') propertyId: string,
    @Param('intakeRequestId') intakeRequestId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.intake.get(propertyId, intakeRequestId, request.authUserId!);
  }

  @Post('sync')
  @RequirePermission('intake.review', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  syncNow(
    @Param('propertyId') propertyId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.intake.syncNow(propertyId, request.authUserId!);
  }

  @Post(':intakeRequestId/approve')
  @RequirePermission('intake.review', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  approve(
    @Param('propertyId') propertyId: string,
    @Param('intakeRequestId') intakeRequestId: string,
    @Body() input: ApproveIntakeRequestDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.intake.approve(
      propertyId,
      intakeRequestId,
      input.bedId,
      request.authUserId!,
    );
  }

  @Post(':intakeRequestId/reject')
  @RequirePermission('intake.review', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  reject(
    @Param('propertyId') propertyId: string,
    @Param('intakeRequestId') intakeRequestId: string,
    @Body() input: RejectIntakeRequestDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.intake.reject(
      propertyId,
      intakeRequestId,
      input.reason,
      request.authUserId!,
    );
  }
}

@Controller('properties/:propertyId/intake-workspace')
export class IntakeWorkspaceController {
  constructor(private readonly intake: IntakeService) {}

  @Get('summary')
  @RequirePermission('lead.manage', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  summary(
    @Param('propertyId') propertyId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.intake.workspaceSummary(propertyId, request.authUserId!);
  }

  @Get('records')
  @RequirePermission('property.read', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  records(
    @Param('propertyId') propertyId: string,
    @Query() query: IntakeWorkspaceQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.intake.workspaceRecords(
      propertyId,
      query,
      request.authUserId!,
    );
  }

  @Post('leads/:leadId/convert')
  @RequirePermission('lead.manage', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  convertLead(
    @Param('propertyId') propertyId: string,
    @Param('leadId') leadId: string,
    @Body() input: ConvertLeadToTenantDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.intake.convertLeadToTenant(
      propertyId,
      leadId,
      input,
      request.authUserId!,
    );
  }
}
