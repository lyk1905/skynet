#include <TargetConditionals.h>
long long SkyOpen(const char *payload);
int SkyHealthy(long long handle);
void SkyPush(long long handle, const void *packet, int length);
int SkyPull(long long handle, void *packet, int capacity);
char *SkyData(long long handle);
void SkyClose(long long handle);
#if TARGET_OS_OSX
char *SkyCheck(long long handle, const char *url);
#endif
