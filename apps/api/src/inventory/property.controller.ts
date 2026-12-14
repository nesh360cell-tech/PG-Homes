import {
  Body,
  Controller,
  Get,
  Param,
  Patch,
  Post,
  Query,
  Req,
} from '@nestjs/common';
import { AuthenticatedRequest } from '../auth/authenticated-request';
import { RequirePermission } from '../authorization/require-permission.decorator';
import { InventoryService } from './inventory.service';
import {
  CreatePropertyDto,
  PropertyQueryDto,
  UpdatePropertyLinksDto,
} from './dto/property.dto';
import { PropertyLinksService } from './property-links.service';
import { EmptyBedsQueryDto } from './dto/bed.dto';

@Controller('properties')
export class PropertyController {
  constructor(
    private readonly inventory: InventoryService,
    private readonly links: PropertyLinksService,
  ) {}

  @Post()
  @RequirePermission('property.manage')
  create(@Body() input: CreatePropertyDto) {
    return this.inventory.createProperty(input);
  }

  @Get()
  @RequirePermission('property.read')
  list(@Query() query: PropertyQueryDto) {
    return this.inventory.listProperties(query);
  }

  @Get(':propertyId')
  @RequirePermission('property.read', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  get(@Param('propertyId') propertyId: string) {
    return this.inventory.getProperty(propertyId);
  }

  @Patch(':propertyId/links')
  @RequirePermission('property.manage', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  updateLinks(
    @Param('propertyId') propertyId: string,
    @Body() input: UpdatePropertyLinksDto,
    @Req() request: AuthenticatedRequest,
  ) {
    return this.links.update(
      propertyId,
      input,
      request.authUserId!,
    );
  }

  @Get(':propertyId/empty-beds')
  @RequirePermission('property.read', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  emptyBeds(
    @Param('propertyId') propertyId: string,
    @Query() query: EmptyBedsQueryDto,
  ) {
    return this.inventory.listEmptyBeds(propertyId, query.capacity);
  }

}
