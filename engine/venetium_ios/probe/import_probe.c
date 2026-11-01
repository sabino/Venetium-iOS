// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// Which of the engine's imports this device's system has not: what calling
// would stop dyld (a lazily bound function it cannot find halts the process,
// weak or not, on iOS 6), or read NULL. Its input is the engine's imports,
// one "LIBRARY_PATH SYMBOL" a line (tools/check-imports.py --device-list
// writes it); its output, the libraries it cannot load and the symbols the
// loaded ones lack.
//
//     import_probe IMPORTS.txt

#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

int main(int argc, char** argv) {
  if (argc < 2) {
    fprintf(stderr, "import_probe IMPORTS.txt\n");
    return 2;
  }
  FILE* file = fopen(argv[1], "r");
  if (!file) {
    perror(argv[1]);
    return 1;
  }
  char path[1024], symbol[1024], last_path[1024] = "";
  void* handle = NULL;
  int checked = 0, missing = 0, libraries_missing = 0;
  while (fscanf(file, "%1023s %1023s", path, symbol) == 2) {
    if (strcmp(path, last_path) != 0) {
      strcpy(last_path, path);
      handle = dlopen(path, RTLD_LAZY);
      if (!handle) {
        printf("no library: %s\n", path);
        libraries_missing++;
      }
    }
    if (!handle) {
      continue;
    }
    checked++;
    // (Mach-O names have a leading underscore; dlsym's do not.)
    const char* name = symbol[0] == '_' ? symbol + 1 : symbol;
    if (!dlsym(handle, name)) {
      printf("missing: %s %s\n", path, symbol);
      missing++;
    }
  }
  fclose(file);
  printf("%d checked, %d missing, %d libraries missing\n", checked, missing,
         libraries_missing);
  return 0;
}
