import { IsOptional, IsString, Length } from 'class-validator';
import { PageQueryDto } from '../../common/pagination-query.dto';

export class BillingListQueryDto extends PageQueryDto {
  @IsOptional()
  @IsString()
  @Length(1, 64)
  propertyId?: string;
}
