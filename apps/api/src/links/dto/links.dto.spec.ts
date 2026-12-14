import 'reflect-metadata';
import { validateSync } from 'class-validator';
import { LinkType } from '../../prisma/generated-prisma';
import { CreateLinkDto } from './links.dto';

describe('CreateLinkDto', () => {
  it('accepts HTTP and HTTPS URLs only', () => {
    const https = Object.assign(new CreateLinkDto(), {
      title: 'Help',
      type: LinkType.URL,
      url: 'https://example.test/help',
    });
    const http = Object.assign(new CreateLinkDto(), {
      title: 'Help',
      type: LinkType.URL,
      url: 'http://example.test/help',
    });
    const javascript = Object.assign(new CreateLinkDto(), {
      title: 'Help',
      type: LinkType.URL,
      url: 'javascript:alert(1)',
    });

    expect(validateSync(https)).toHaveLength(0);
    expect(validateSync(http)).toHaveLength(0);
    expect(validateSync(javascript)).not.toHaveLength(0);
  });
});
