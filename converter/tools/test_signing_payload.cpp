// Stands in for a downloaded game in test_signing.sh. Built twice: as an iOS library, and as an ordinary Mac
// program that is then converted and loaded like a library.
#include <stdio.h>
#include <string>
static std::string built = std::string("constructor") + " ran";  // needs C++ start-up code to have run
thread_local int counter = 41;                                    // needs thread-local storage to be set up
extern "C" int payload_answer() { return built == "constructor ran" ? ++counter : -1; }
#ifdef PROGRAM
int main(int argc, char **argv) {
    printf("  Mac program: main() called with %d arguments, first is \"%s\", %s, answer %d\n", argc, argv[0], built.c_str(), payload_answer());
    return 7;
}
#endif
