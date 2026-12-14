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
} from '@nestjs/common';
import { AuthenticatedRequest } from '../auth/authenticated-request';
import { RequirePermission } from '../authorization/require-permission.decorator';
import {
  CreateLinkDto,
  LinkCategoryDto,
  LinkListQueryDto,
  UpdateLinkDto,
} from './dto/links.dto';
import { LinksService } from './links.service';

@Controller('links')
export class LinksController {
  constructor(private readonly links: LinksService) {}

  @Get('summary')
  @RequirePermission('property.read')
  summary(
    @Query() query: LinkListQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.links.summary(request.authUserId!, query);
  }

  @Get()
  @RequirePermission('property.read', { propertyIdSource: 'query' })
  list(
    @Query() query: LinkListQueryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.links.list(request.authUserId!, query);
  }

  @Post()
  @RequirePermission('property.read')
  create(
    @Body() input: CreateLinkDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.links.create(request.authUserId!, input);
  }

  @Patch(':id')
  @RequirePermission('property.read')
  update(
    @Param('id') linkId: string,
    @Body() input: UpdateLinkDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.links.update(request.authUserId!, linkId, input);
  }

  @Delete(':id')
  @RequirePermission('property.read')
  remove(
    @Param('id') linkId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.links.remove(request.authUserId!, linkId);
  }
}

@Controller('link-categories')
export class LinkCategoriesController {
  constructor(private readonly links: LinksService) {}

  @Get()
  @RequirePermission('property.read')
  list(@Req() request: AuthenticatedRequest) {
    return this.links.categories(request.authUserId!);
  }

  @Post()
  @RequirePermission('property.manage')
  create(
    @Body() input: LinkCategoryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.links.createCategory(request.authUserId!, input);
  }

  @Patch(':id')
  @RequirePermission('property.manage')
  update(
    @Param('id') categoryId: string,
    @Body() input: LinkCategoryDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.links.updateCategory(
      request.authUserId!,
      categoryId,
      input,
    );
  }

  @Delete(':id')
  @RequirePermission('property.manage')
  remove(
    @Param('id') categoryId: string,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.links.removeCategory(request.authUserId!, categoryId);
  }
}
