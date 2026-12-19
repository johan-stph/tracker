#pragma once
#include <stdint.h>

// The Swift store actor owns the handle and serializes access, including close.
// Inputs are borrowed for one call. Free each returned string with tracker_free.
typedef struct TrackerHandle TrackerHandle;
TrackerHandle *tracker_open(char **error);
void tracker_close(TrackerHandle *handle);
void tracker_free(char *result);
int64_t tracker_version(TrackerHandle *handle, char **error);
char *tracker_call(TrackerHandle *handle, const char *workspace, const char *request, char **error);
