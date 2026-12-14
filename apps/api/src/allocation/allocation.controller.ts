import {
  Body,
  Controller,
  Get,
  Param,
  Post,
  Patch,
  Query,
  Req,
  UseGuards,
} from '@nestjs/common';
import { SessionAuthGuard } from '../auth/session-auth.guard';
import { AuthenticatedRequest } from '../auth/authenticated-request';
import { RequirePermission } from '../authorization/require-permission.decorator';
import { AllocationListQueryDto } from './dto/allocation-list.dto';
import {
  CreateAllocationDto,
  MoveOutDto,
  TransferAllocationDto,
  UpdateExpectedMoveOutDto,
} from './dto/allocation.dto';
import { AllocationService } from './allocation.service';

@Controller()
@UseGuards(SessionAuthGuard)
export class AllocationController {
  constructor(private readonly allocations: AllocationService) {}

  @Get('allocations')
  @RequirePermission('allocation.read', { propertyIdSource: 'query' })
  list(
    @Query() query: AllocationListQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.allocations.list(query, request.authUserId!);
  }

  @Post('allocations')
  create(
    @Body() input: CreateAllocationDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.allocations.create(input, request.authUserId!);
  }

  @Post('allocations/:allocationId/transfer')
  transfer(
    @Param('allocationId') allocationId: string,
    @Body() input: TransferAllocationDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.allocations.transfer(
      allocationId,
      input,
      request.authUserId!,
    );
  }

  @Patch('allocations/:allocationId/expected-move-out')
  updateExpectedMoveOut(
    @Param('allocationId') allocationId: string,
    @Body() input: UpdateExpectedMoveOutDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.allocations.updateExpectedMoveOut(
      allocationId,
      input,
      request.authUserId!,
    );
  }

  @Post('move-outs')
  moveOut(
    @Body() input: MoveOutDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.allocations.moveOut(input, request.authUserId!);
  }
}
