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
  ChangeRequestScopeQueryDto,
  ChangeRequestQueryDto,
  CreateChangeRequestDto,
  ReviewChangeRequestDto,
} from './dto/change-request.dto';
import { ChangeRequestService } from './change-request.service';

@Controller('inventory/change-requests')
export class ChangeRequestController {
  constructor(private readonly requests: ChangeRequestService) {}

  @Get('summary')
  @RequirePermission('inventory.request', {
    propertyIdSource: 'query',
  })
  summary(@Query() query: ChangeRequestScopeQueryDto) {
    return this.requests.summary(query.propertyId);
  }

  @Get(':requestId')
  @RequirePermission('inventory.request')
  get(@Param('requestId') requestId: string) {
    return this.requests.get(requestId);
  }

  @Get()
  @RequirePermission('inventory.request', {
    propertyIdSource: 'query',
  })
  list(@Query() query: ChangeRequestQueryDto) {
    return this.requests.list(query);
  }

  @Post()
  @RequirePermission('inventory.request', {
    propertyIdSource: 'body',
  })
  create(
    @Body() input: CreateChangeRequestDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.requests.create(input, request.authUserId!);
  }

  @Post(':requestId/approve')
  @RequirePermission('inventory.request.review', { sensitive: false })
  approve(
    @Param('requestId') requestId: string,
    @Body() input: ReviewChangeRequestDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.requests.approve(
      requestId,
      input.reason,
      request.authUserId!,
    );
  }

  @Post(':requestId/reject')
  @RequirePermission('inventory.request.review', { sensitive: false })
  reject(
    @Param('requestId') requestId: string,
    @Body() input: ReviewChangeRequestDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.requests.reject(
      requestId,
      input.reason,
      request.authUserId!,
    );
  }
}
