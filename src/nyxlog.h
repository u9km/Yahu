#pragma once
#ifdef __cplusplus
extern "C" {
#endif
void NyxLogInit(void);
void NyxLog(const char* fmt, ...);
#ifdef __cplusplus
}
#endif
