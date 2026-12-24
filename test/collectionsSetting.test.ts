import { parseCollections } from '../src/config/env';

describe('COLLECTIONS setting (like Plex\'s minimum automatic collection size)', () => {
  it('empty, disabled and false turn collections off', () => {
    for (const v of [undefined, '', ' ', 'disabled', 'DISABLED', 'false']) expect(parseCollections(v)).toBe(0);
  });

  it('1-4 are the minimum number of shows', () => {
    expect(['1', '2', '3', '4', ' 3 '].map(parseCollections)).toEqual([1, 2, 3, 4, 3]);
  });

  it('true of older versions means the default 2', () => {
    expect(parseCollections('true')).toBe(2);
  });

  it('anything else is invalid', () => {
    for (const v of ['0', '5', 'yes', '2.5']) expect(parseCollections(v)).toBeNaN();
  });
});
