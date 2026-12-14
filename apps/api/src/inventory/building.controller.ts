import {
  Body,
  Controller,
  Get,
  Param,
  Post,
  Query,
} from '@nestjs/common';
import { RequirePermission } from '../authorization/require-permission.decorator';
import { InventoryService } from './inventory.service';
import {
  BuildingQueryDto,
  CreateBuildingDto,
} from './dto/building.dto';

const readPropertyPermission = RequirePermission('property.read', {
  propertyIdSource: 'params',
  propertyIdKey: 'propertyId',
});
@Controller('properties/:propertyId/buildings')
export class BuildingController {
  constructor(private readonly inventory: InventoryService) {}

  @Post()
  @RequirePermission('inventory.manage', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  create(
    @Param('propertyId') propertyId: string,
    @Body() input: CreateBuildingDto,
  ) {
    return this.inventory.createBuilding(propertyId, input);
  }

  @Get()
  @RequirePermission('property.read', {
    propertyIdSource: 'params',
    propertyIdKey: 'propertyId',
  })
  list(
    @Param('propertyId') propertyId: string,
    @Query() query: BuildingQueryDto,
  ) {
    return this.inventory.listBuildings(propertyId, query);
  }

  @Get(':buildingId')
  @readPropertyPermission
  get(
    @Param('propertyId') propertyId: string,
    @Param('buildingId') buildingId: string,
  ) {
    return this.inventory.getBuilding(propertyId, buildingId);
  }

}
