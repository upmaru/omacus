// Writes down in which order a program waits for the disk and gives files their names,
// which decides what is left after a power loss. For LD_PRELOAD, in tests only.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static void note(const char *what, const char *name) {
  FILE *log = fopen(getenv("DISK_LOG"), "a");
  if (log) { fprintf(log, "%s %s\n", what, name); fclose(log); }
}

static void waited(int fd) {
  char link[64], name[4096];
  snprintf(link, sizeof link, "/proc/self/fd/%d", fd);
  ssize_t size = readlink(link, name, sizeof name - 1);
  if (size > 0) { name[size] = 0; note("sync", name); }
}

int fsync(int fd) {
  int (*real)(int) = dlsym(RTLD_NEXT, "fsync");
  int result = real(fd);
  if (result == 0) waited(fd);
  return result;
}

int rename(const char *from, const char *to) {
  int (*real)(const char *, const char *) = dlsym(RTLD_NEXT, "rename");
  int result = real(from, to);
  if (result == 0) note("name", to);
  return result;
}
