import pytest


@pytest.mark.parametrize(("values", "expected"), [([2, -1, 4], 5), ([], 0)])
def test_total(values, expected):
    assert sum(values) == expected
