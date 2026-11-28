const total = require('./total');

test('sum of signed integers', () => {
  expect(total([2, -1, 4])).toBe(5);
});
