import { IsOptional, IsString, Length } from 'class-validator';
import { PageQueryDto } from '../../common/pagination-query.dto';

export class AllocationListQueryDto extends PageQueryDto {
  @IsOptional()
  @IsString()
  @Length(1, 64)
  propertyId?: string;
}
