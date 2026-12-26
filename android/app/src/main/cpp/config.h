/* Hand-written config.h for building libntfs-3g with the Android NDK (bionic). */
#ifndef SSD_NTFS_CONFIG_H
#define SSD_NTFS_CONFIG_H

#define PACKAGE_NAME "ntfs-3g"
#define PACKAGE_VERSION "2022.10.3"
#define VERSION "2022.10.3"
#define STDC_HEADERS 1

#define HAVE_CTYPE_H 1
#define HAVE_ENDIAN_H 1
#define HAVE_BYTESWAP_H 1
#define HAVE_ERRNO_H 1
#define HAVE_FCNTL_H 1
#define HAVE_INTTYPES_H 1
#define HAVE_LIMITS_H 1
#define HAVE_LOCALE_H 1
#define HAVE_STDARG_H 1
#define HAVE_STDDEF_H 1
#define HAVE_STDINT_H 1
#define HAVE_STDIO_H 1
#define HAVE_STDLIB_H 1
#define HAVE_STRING_H 1
#define HAVE_SYS_IOCTL_H 1
#define HAVE_SYS_PARAM_H 1
#define HAVE_SYS_STAT_H 1
#define HAVE_SYS_TYPES_H 1
#define HAVE_SYS_SYSMACROS_H 1
#define HAVE_TIME_H 1
#define HAVE_UNISTD_H 1
#define HAVE_WCHAR_H 1
#define HAVE_LINUX_FS_H 1

#define HAVE_CLOCK_GETTIME 1
#define HAVE_GETTIMEOFDAY 1
#define HAVE_MBSINIT 1
#define HAVE_STRSEP 1
#define HAVE_FFS 1
#define HAVE_REALPATH 1

/* We supply our own device operations (USB), never the Unix ones. */
#define NO_NTFS_DEVICE_DEFAULT_IO_OPS 1

#define HAVE_LINUX_HDREG_H 1

/* bionic keeps these outside the headers ntfs-3g expects. */
#include <strings.h>          /* ffs */
#include <sys/types.h>
#include <sys/sysmacros.h>    /* major, minor, makedev */
#include <sys/stat.h>
#ifndef S_IREAD
#define S_IREAD S_IRUSR
#define S_IWRITE S_IWUSR
#define S_IEXEC S_IXUSR
#endif

#endif
