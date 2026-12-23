// Unit-test header, standard library only. It defines main, so exactly one translation unit of
// each executable includes it: the _test.cpp file, never the source file paired with it.
#include <cstdio>
#include <vector>

namespace check {
struct Test {
  const char *name;
  void (*body)();
};
static std::vector<Test> tests;
static const char *current = "";
static bool current_failed = false;
} // namespace check

// TEST(name) { ... } registers one test.
#define TEST(name)                                                                                 \
  static void test_##name();                                                                       \
  static const bool registered_##name = (check::tests.push_back({#name, test_##name}), true);      \
  static void test_##name()

// A CHECK that does not hold fails the current test, which runs on. The body stays in the macro:
// the dead-code guard reports a function that only a macro calls. The line goes to stderr, which
// is unbuffered, so it survives a test that aborts right after.
#define CHECK(condition)                                                                           \
  do {                                                                                             \
    if (!(condition)) {                                                                            \
      std::fprintf(stderr, "%s:%d: %s: CHECK(%s) failed\n", __FILE__, __LINE__, check::current,    \
                   #condition);                                                                    \
      check::current_failed = true;                                                                \
    }                                                                                              \
  } while (false)

int main() {
  int failed = 0;
  for (const check::Test &test : check::tests) {
    check::current = test.name;
    check::current_failed = false;
    test.body();
    if (check::current_failed) {
      ++failed;
    }
  }
  std::printf("%zu tests, %d failed\n", check::tests.size(), failed);
  return failed > 0 || check::tests.empty() ? 1 : 0;
}
