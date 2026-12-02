#pragma once
#include <stdint.h>
#include <libproc.h>
typedef void (*NetReceiver)(const char *, uint64_t, uint64_t, void *);
typedef void (*ProcessReceiver)(int, uint64_t, const char *, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, void *);
void enumerate_interfaces(NetReceiver receive, void *context);
void enumerate_processes(ProcessReceiver receive, void *context);
