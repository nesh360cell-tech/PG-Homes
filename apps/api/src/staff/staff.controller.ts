import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  Patch,
  Post,
  Query,
  Req,
  UseGuards,
} from '@nestjs/common';
import { RequirePermission } from '../authorization/require-permission.decorator';
import { AuthRateLimitGuard } from '../auth/auth-rate-limit.guard';
import { AuthenticatedRequest } from '../auth/authenticated-request';
import {
  AcceptStaffInvitationDto,
  CreateStaffRoleDto,
  DeactivateStaffDto,
  InviteStaffDto,
  StaffListQueryDto,
  UpdateStaffRoleDto,
  UpdateStaffMembershipDto,
} from './dto/staff.dto';
import { StaffService } from './staff.service';

@Controller('staff')
export class StaffController {
  constructor(private readonly staff: StaffService) {}

  @Get('roles')
  @RequirePermission('role.grant', { sensitive: false })
  listAssignableRoles(@Req() request: AuthenticatedRequest) {
    return this.staff.listAssignableRoles(request.authUserId!);
  }

  @Get('permissions')
  @RequirePermission('role.grant', { sensitive: false })
  listPermissions() {
    return this.staff.listPermissions();
  }

  @Post('roles')
  @RequirePermission('role.grant', {
    entityType: 'Role',
    entityIdSource: 'body',
    entityIdParam: 'name',
    auditAction: 'role.created',
  })
  createRole(
    @Body() input: CreateStaffRoleDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.staff.createRole(input, request.authUserId!);
  }

  @Patch('roles/:roleId')
  @RequirePermission('role.grant', {
    entityType: 'Role',
    entityIdParam: 'roleId',
    auditAction: 'role.updated',
  })
  updateRole(
    @Param('roleId') roleId: string,
    @Body() input: UpdateStaffRoleDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.staff.updateRole(roleId, input, request.authUserId!);
  }

  @Get()
  @RequirePermission('staff.manage', {
    propertyIdSource: 'query',
    propertyIdKey: 'propertyId',
  })
  list(@Query() query: StaffListQueryDto) {
    return this.staff.list(query);
  }

  @Post('invitations')
  @RequirePermission('role.grant', {
    entityType: 'StaffInvitation',
    entityIdSource: 'body',
    entityIdParam: 'email',
    auditAction: 'staff.invited',
  })
  invite(
    @Body() input: InviteStaffDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.staff.invite(input, request.authUserId!);
  }

  @Post('accept-invitation')
  @UseGuards(AuthRateLimitGuard)
  acceptInvitation(@Body() input: AcceptStaffInvitationDto) {
    return this.staff.acceptInvitation(input);
  }

  @Patch(':membershipId')
  @RequirePermission('role.grant', {
    entityType: 'UserMembership',
    entityIdParam: 'membershipId',
    auditAction: 'staff.role_or_property_scope_updated',
  })
  update(
    @Param('membershipId') membershipId: string,
    @Body() input: UpdateStaffMembershipDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.staff.updateMembership(
      membershipId,
      input,
      request.authUserId!,
    );
  }

  @Delete(':membershipId')
  @RequirePermission('role.grant', {
    entityType: 'UserMembership',
    entityIdParam: 'membershipId',
    auditAction: 'staff.membership_deactivated',
  })
  deactivate(
    @Param('membershipId') membershipId: string,
    @Body() input: DeactivateStaffDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.staff.deactivateMembership(
      membershipId,
      request.authUserId!,
    );
  }
}
