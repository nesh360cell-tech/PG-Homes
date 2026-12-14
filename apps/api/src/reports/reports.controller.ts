import {
  Body,
  Controller,
  Get,
  Param,
  Post,
  Query,
  Req,
  StreamableFile,
  UseGuards,
} from '@nestjs/common';
import { AuthenticatedRequest } from '../auth/authenticated-request';
import { SessionAuthGuard } from '../auth/session-auth.guard';
import {
  CreateReportRunDto,
  ReportQueryDto,
  ReportRunListQueryDto,
} from './dto/reports.dto';
import { ReportsService } from './reports.service';

@Controller('reports')
@UseGuards(SessionAuthGuard)
export class ReportsController {
  constructor(private readonly reports: ReportsService) {}

  @Get('occupancy')
  occupancy(
    @Query() query: ReportQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.reports.occupancy(request.authUserId!, query);
  }

  @Get('collections')
  collections(
    @Query() query: ReportQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.reports.collections(request.authUserId!, query);
  }

  @Get('runs')
  listRuns(
    @Query() query: ReportRunListQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.reports.listRuns(request.authUserId!, query);
  }

  @Post('runs')
  createRun(
    @Body() input: CreateReportRunDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.reports.createRun(request.authUserId!, input);
  }

  @Get('runs/:runId/download')
  async downloadRun(
    @Param('runId') runId: string,
    @Req() request: AuthenticatedRequest,
  ): Promise<StreamableFile> {
    const { csv, fileName } = await this.reports.downloadRun(
      request.authUserId!,
      runId,
    );
    return new StreamableFile(Buffer.from(csv), {
      type: 'text/csv; charset=utf-8',
      disposition: `attachment; filename="${fileName}"`,
    });
  }

  @Get('runs/:runId')
  getRun(
    @Param('runId') runId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.reports.getRun(request.authUserId!, runId);
  }
}
