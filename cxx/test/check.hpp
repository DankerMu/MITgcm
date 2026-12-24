// Unit-test header, standard library only. It defines main, so exactly one translation unit of
// each executable includes it: the _test.cpp file, never the source file paired with it.
#include <cstdio>
#include <cstdlib>
#include <vector>

namespace check {
struct Test {
  const char *name;
  void (*body)();
};
static std::vector<Test> tests;
static const char *current = nullptr; // null while no test is running
static bool current_failed = false;

namespace {
struct Registration {
  Registration(const char *name, void (*body)()) { tests.push_back({name, body}); }
};
} // namespace
} // namespace check

// TEST(name) { ... } registers one test in declaration order. The call operator
// has no function name to hide a free function. Keep registration objects out of
// the body's lookup scope and both implementation namespaces local to the file.
#define TEST(name)                                                                                 \
  namespace {                                                                                      \
  namespace check_cases {                                                                          \
  struct TestCase##name {                                                                          \
    void operator()() const;                                                                       \
  };                                                                                               \
  }                                                                                                \
  namespace check_registrations {                                                                  \
  const ::check::Registration registered_##name{#name, [] { check_cases::TestCase##name{}(); }};   \
  }                                                                                                \
  }                                                                                                \
  void check_cases::TestCase##name::operator()() const

// A CHECK that does not hold fails the current test, which runs on. The body stays in the macro:
// the dead-code guard reports a function that only a macro calls. The line goes to stderr, which
// is unbuffered, so it survives a test that aborts right after. While no test is running (static
// initialisation and destruction) no test would count the failure, so the program aborts.
#define CHECK(condition)                                                                           \
  do {                                                                                             \
    if (!(condition)) {                                                                            \
      std::fprintf(stderr, "%s:%d: %s: CHECK(%s) failed\n", __FILE__, __LINE__,                    \
                   check::current ? check::current : "(no test)", #condition);                     \
      check::current_failed = true;                                                                \
      if (!check::current) {                                                                       \
        std::abort();                                                                              \
      }                                                                                            \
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
  check::current = nullptr;
  // The newline ends a line the tests left open. The flush keeps the summary if a CHECK in a static
  // destructor aborts: stdout is flushed only after those have run.
  std::printf("\n%zu tests, %d failed\n", check::tests.size(), failed);
  std::fflush(stdout);
  return failed > 0 || check::tests.empty() ? 1 : 0;
}
