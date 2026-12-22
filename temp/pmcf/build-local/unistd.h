/*
 * Build shim, NOT vendor code.
 *
 * CIX's pm_config/csupm_bin_config.c includes <unistd.h> but does not call any
 * POSIX function: the only externals it needs are time()/strtoll (from <time.h>),
 * stdio, string, assert. This empty header exists so the vendor generator can be
 * compiled with clang/MSVC on Windows for offline validation, without editing
 * vendor sources. Verified by compiling the real file with this shim present.
 */
#ifndef MSR1_UNISTD_SHIM_H
#define MSR1_UNISTD_SHIM_H
#endif
