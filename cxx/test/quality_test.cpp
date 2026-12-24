#include "check.hpp"

bool is_digit(unsigned int value);

TEST(decimal_digits) {
  CHECK(is_digit(0));
  CHECK(is_digit(9));
  CHECK(!is_digit(10));
}
