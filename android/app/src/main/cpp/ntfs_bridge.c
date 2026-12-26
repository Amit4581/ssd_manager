/*
 * JNI bridge between SSD Manager's USB driver (Kotlin) and libntfs-3g.
 * libntfs-3g does all NTFS bookkeeping; every sector it reads or writes
 * goes through com.ssdmanager.app.NtfsBlockDevice.
 *
 * This file is distributed under the GNU GPL v2 or later, like libntfs-3g.
 */
#include "config.h"

#include <jni.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/ioctl.h>
#include <linux/fs.h>
#include <android/log.h>

#include "types.h"
#include "device.h"
#include "volume.h"
#include "inode.h"
#include "dir.h"
#include "attrib.h"
#include "unistr.h"
#include "logging.h"

#define TAG "ssd_ntfs"
#define CHUNK (1024 * 1024)

static JavaVM *g_vm;
static jmethodID m_read, m_write, m_flush;
static jmethodID m_progress;

typedef struct {
    jobject dev;       /* global ref to NtfsBlockDevice */
    jbyteArray buf;    /* global ref, CHUNK bytes, reused for transfers */
    s64 pos;
    s64 size;
    int sector;
    int read_only;
} bridge_t;

static JNIEnv *env_now(void) {
    JNIEnv *env = NULL;
    (*g_vm)->GetEnv(g_vm, (void **)&env, JNI_VERSION_1_6);
    return env;
}

/* ------------------------------------------------------------ device ops */

static int b_open(struct ntfs_device *dev, int flags) {
    bridge_t *b = dev->d_private;
    if ((flags & O_ACCMODE) != O_RDONLY && b->read_only) {
        errno = EROFS;
        return -1;
    }
    if ((flags & O_ACCMODE) == O_RDONLY) NDevSetReadOnly(dev);
    NDevSetOpen(dev);
    b->pos = 0;
    return 0;
}

static int b_sync(struct ntfs_device *dev) {
    bridge_t *b = dev->d_private;
    JNIEnv *env = env_now();
    (*env)->CallVoidMethod(env, b->dev, m_flush);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        errno = EIO;
        return -1;
    }
    return 0;
}

static int b_close(struct ntfs_device *dev) {
    if (NDevDirty(dev)) b_sync(dev);
    NDevClearOpen(dev);
    return 0;
}

static s64 b_seek(struct ntfs_device *dev, s64 offset, int whence) {
    bridge_t *b = dev->d_private;
    switch (whence) {
        case SEEK_SET: b->pos = offset; break;
        case SEEK_CUR: b->pos += offset; break;
        case SEEK_END: b->pos = b->size + offset; break;
        default: errno = EINVAL; return -1;
    }
    return b->pos;
}

static s64 b_pread(struct ntfs_device *dev, void *out, s64 count, s64 offset) {
    bridge_t *b = dev->d_private;
    JNIEnv *env = env_now();
    s64 done = 0;
    if (offset >= b->size) return 0;
    if (offset + count > b->size) count = b->size - offset;
    while (done < count) {
        jint n = (jint)((count - done) > CHUNK ? CHUNK : (count - done));
        jint r = (*env)->CallIntMethod(env, b->dev, m_read, (jlong)(offset + done), b->buf, n);
        if ((*env)->ExceptionCheck(env)) {
            (*env)->ExceptionClear(env);
            errno = EIO;
            return done ? done : -1;
        }
        if (r <= 0) break;
        (*env)->GetByteArrayRegion(env, b->buf, 0, r, (jbyte *)out + done);
        done += r;
    }
    return done;
}

static s64 b_pwrite(struct ntfs_device *dev, const void *in, s64 count, s64 offset) {
    bridge_t *b = dev->d_private;
    JNIEnv *env = env_now();
    s64 done = 0;
    if (NDevReadOnly(dev)) {
        errno = EROFS;
        return -1;
    }
    if (offset + count > b->size) {
        errno = ENOSPC;
        return -1;
    }
    NDevSetDirty(dev);
    while (done < count) {
        jint n = (jint)((count - done) > CHUNK ? CHUNK : (count - done));
        (*env)->SetByteArrayRegion(env, b->buf, 0, n, (const jbyte *)in + done);
        jint r = (*env)->CallIntMethod(env, b->dev, m_write, (jlong)(offset + done), b->buf, n);
        if ((*env)->ExceptionCheck(env)) {
            (*env)->ExceptionClear(env);
            errno = EIO;
            return done ? done : -1;
        }
        if (r <= 0) break;
        done += r;
    }
    return done;
}

static s64 b_read(struct ntfs_device *dev, void *buf, s64 count) {
    bridge_t *b = dev->d_private;
    s64 r = b_pread(dev, buf, count, b->pos);
    if (r > 0) b->pos += r;
    return r;
}

static s64 b_write(struct ntfs_device *dev, const void *buf, s64 count) {
    bridge_t *b = dev->d_private;
    s64 r = b_pwrite(dev, buf, count, b->pos);
    if (r > 0) b->pos += r;
    return r;
}

static int b_stat(struct ntfs_device *dev, struct stat *st) {
    bridge_t *b = dev->d_private;
    memset(st, 0, sizeof(*st));
    st->st_mode = S_IFBLK;
    st->st_size = b->size;
    return 0;
}

static int b_ioctl(struct ntfs_device *dev, unsigned long request, void *argp) {
    bridge_t *b = dev->d_private;
    switch (request) {
        case BLKGETSIZE64: *(u64 *)argp = (u64)b->size; return 0;
        case BLKGETSIZE: *(unsigned long *)argp = (unsigned long)(b->size / 512); return 0;
        case BLKSSZGET: *(int *)argp = b->sector; return 0;
        case BLKBSZSET: return 0;
    }
    errno = EOPNOTSUPP;
    return -1;
}

static struct ntfs_device_operations bridge_ops = {
    .open = b_open, .close = b_close, .seek = b_seek, .read = b_read,
    .write = b_write, .pread = b_pread, .pwrite = b_pwrite, .sync = b_sync,
    .stat = b_stat, .ioctl = b_ioctl,
};

/* ------------------------------------------------------------ helpers */

static void throw_io(JNIEnv *env, int err, const char *what) {
    char msg[256];
    const char *why;
    switch (err) {
        case EPERM:
            why = "Windows did not shut the drive down fully (Fast Startup or hibernation). "
                  "Connect it to Windows, open it, and use \"Safely Remove\" or shut down with Shift held";
            break;
        case ENOSPC: why = "The drive is full"; break;
        case EEXIST: why = "An item with that name already exists"; break;
        case ENOENT: why = "Item not found"; break;
        case ENOTEMPTY: why = "The folder is not empty"; break;
        case EROFS: why = "The drive is read-only"; break;
        case EIO: why = "USB read/write error. Check the cable and that the SSD has enough power"; break;
        default: why = strerror(err); break;
    }
    snprintf(msg, sizeof msg, "%s: %s", what, why);
    jclass ex = (*env)->FindClass(env, "java/io/IOException");
    (*env)->ThrowNew(env, ex, msg);
}

static int to_ucs(JNIEnv *env, jstring name, ntfschar **out) {
    const char *utf = (*env)->GetStringUTFChars(env, name, NULL);
    int len = ntfs_mbstoucs(utf, out);
    (*env)->ReleaseStringUTFChars(env, name, utf);
    return len;
}

JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
    g_vm = vm;
    JNIEnv *env;
    if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return -1;
    jclass dc = (*env)->FindClass(env, "com/ssdmanager/app/NtfsBlockDevice");
    m_read = (*env)->GetMethodID(env, dc, "read", "(J[BI)I");
    m_write = (*env)->GetMethodID(env, dc, "write", "(J[BI)I");
    m_flush = (*env)->GetMethodID(env, dc, "flush", "()V");
    jclass pc = (*env)->FindClass(env, "com/ssdmanager/app/NtfsProgress");
    m_progress = (*env)->GetMethodID(env, pc, "onProgress", "(J)Z");
    ntfs_set_char_encoding("utf8");
    ntfs_log_set_handler(ntfs_log_handler_null);
    return JNI_VERSION_1_6;
}

/* ------------------------------------------------------------ JNI API */

#define FN(name) Java_com_ssdmanager_app_Ntfs3g_##name

JNIEXPORT jlong JNICALL FN(mount)(JNIEnv *env, jclass cls, jobject dev, jlong size, jint sector,
                                  jboolean readOnly) {
    bridge_t *b = calloc(1, sizeof(bridge_t));
    b->dev = (*env)->NewGlobalRef(env, dev);
    b->buf = (*env)->NewGlobalRef(env, (*env)->NewByteArray(env, CHUNK));
    b->size = size;
    b->sector = sector;
    b->read_only = readOnly;
    struct ntfs_device *nd = ntfs_device_alloc("usb", 0, &bridge_ops, b);
    if (!nd) {
        throw_io(env, errno, "Could not prepare the drive");
        return 0;
    }
    ntfs_volume *vol = ntfs_device_mount(nd, readOnly ? NTFS_MNT_RDONLY : NTFS_MNT_RECOVER);
    if (!vol) {
        int err = errno;
        ntfs_device_free(nd);
        (*env)->DeleteGlobalRef(env, b->buf);
        (*env)->DeleteGlobalRef(env, b->dev);
        free(b);
        throw_io(env, err, "Could not open the drive for writing");
        return 0;
    }
    return (jlong)(intptr_t)vol;
}

JNIEXPORT void JNICALL FN(unmount)(JNIEnv *env, jclass cls, jlong v) {
    ntfs_volume *vol = (ntfs_volume *)(intptr_t)v;
    if (!vol) return;
    bridge_t *b = vol->dev->d_private;
    int r = ntfs_umount(vol, FALSE); /* flushes everything and frees the device */
    int err = errno;
    (*env)->DeleteGlobalRef(env, b->buf);
    (*env)->DeleteGlobalRef(env, b->dev);
    free(b);
    if (r) throw_io(env, err, "Could not finish writing to the drive");
}

/* Returns the MFT number of [name] inside folder [dirRef], or -1. */
JNIEXPORT jlong JNICALL FN(lookup)(JNIEnv *env, jclass cls, jlong v, jlong dirRef, jstring name) {
    ntfs_volume *vol = (ntfs_volume *)(intptr_t)v;
    ntfschar *uname = NULL;
    int ulen = to_ucs(env, name, &uname);
    if (ulen < 0) return -1;
    ntfs_inode *dir = ntfs_inode_open(vol, (MFT_REF)dirRef);
    if (!dir) {
        free(uname);
        throw_io(env, errno, "Could not open folder");
        return -1;
    }
    u64 r = ntfs_inode_lookup_by_name(dir, uname, ulen);
    ntfs_inode_close(dir);
    free(uname);
    return r == (u64)-1 ? -1 : (jlong)MREF(r);
}

static ntfs_inode *create(JNIEnv *env, ntfs_volume *vol, jlong dirRef, jstring name, mode_t type,
                          ntfs_inode **dir_out) {
    ntfschar *uname = NULL;
    int ulen = to_ucs(env, name, &uname);
    if (ulen <= 0 || ulen > 255) {
        free(uname);
        throw_io(env, EINVAL, "Invalid name");
        return NULL;
    }
    ntfs_inode *dir = ntfs_inode_open(vol, (MFT_REF)dirRef);
    if (!dir) {
        free(uname);
        throw_io(env, errno, "Could not open folder");
        return NULL;
    }
    if (ntfs_inode_lookup_by_name(dir, uname, ulen) != (u64)-1) {
        ntfs_inode_close(dir);
        free(uname);
        throw_io(env, EEXIST, "Could not create");
        return NULL;
    }
    ntfs_inode *ni = ntfs_create(dir, const_cpu_to_le32(0), uname, (u8)ulen, type);
    int err = errno;
    free(uname);
    if (!ni) {
        ntfs_inode_close(dir);
        throw_io(env, err, "Could not create");
        return NULL;
    }
    *dir_out = dir;
    return ni;
}

JNIEXPORT jlong JNICALL FN(mkdir)(JNIEnv *env, jclass cls, jlong v, jlong dirRef, jstring name) {
    ntfs_inode *dir = NULL;
    ntfs_inode *ni = create(env, (ntfs_volume *)(intptr_t)v, dirRef, name, S_IFDIR, &dir);
    if (!ni) return -1;
    jlong ref = (jlong)ni->mft_no;
    ntfs_inode_close_in_dir(ni, dir);
    ntfs_inode_close(dir);
    return ref;
}

/* Deletes [name] (a file or an empty folder) from folder [dirRef]. */
JNIEXPORT void JNICALL FN(remove)(JNIEnv *env, jclass cls, jlong v, jlong dirRef, jstring name) {
    ntfs_volume *vol = (ntfs_volume *)(intptr_t)v;
    ntfschar *uname = NULL;
    int ulen = to_ucs(env, name, &uname);
    ntfs_inode *dir = ntfs_inode_open(vol, (MFT_REF)dirRef);
    if (!dir) {
        free(uname);
        throw_io(env, errno, "Could not open folder");
        return;
    }
    u64 r = ntfs_inode_lookup_by_name(dir, uname, ulen);
    if (r == (u64)-1) {
        ntfs_inode_close(dir);
        free(uname);
        return;
    }
    ntfs_inode *ni = ntfs_inode_open(vol, MREF(r));
    int res, err;
    if (ni) {
        /* ntfs_delete closes both ni and dir, whatever the outcome. */
        res = ntfs_delete(vol, NULL, ni, dir, uname, (u8)ulen);
        err = errno;
    } else {
        res = -1;
        err = errno;
        ntfs_inode_close(dir);
    }
    free(uname);
    if (res) throw_io(env, err, "Could not delete");
}

/*
 * Creates [name] in [dirRef] and fills it with the local file [path].
 * [cb].onProgress(bytes) returning false cancels; the partial file is removed.
 */
JNIEXPORT jlong JNICALL FN(writeFile)(JNIEnv *env, jclass cls, jlong v, jlong dirRef, jstring name,
                                      jstring path, jobject cb) {
    ntfs_volume *vol = (ntfs_volume *)(intptr_t)v;
    const char *cpath = (*env)->GetStringUTFChars(env, path, NULL);
    FILE *in = fopen(cpath, "rb");
    (*env)->ReleaseStringUTFChars(env, path, cpath);
    if (!in) {
        throw_io(env, errno, "Could not read the phone file");
        return -1;
    }
    ntfs_inode *dir = NULL;
    ntfs_inode *ni = create(env, vol, dirRef, name, S_IFREG, &dir);
    if (!ni) {
        fclose(in);
        return -1;
    }
    jlong ref = (jlong)ni->mft_no;
    int err = 0;
    int cancelled = 0;
    ntfs_attr *na = ntfs_attr_open(ni, AT_DATA, AT_UNNAMED, 0);
    if (!na) err = errno ? errno : EIO;
    char *buf = malloc(CHUNK);
    s64 pos = 0;
    while (!err && buf) {
        size_t n = fread(buf, 1, CHUNK, in);
        if (n == 0) {
            if (ferror(in)) err = EIO;
            break;
        }
        s64 w = ntfs_attr_pwrite(na, pos, (s64)n, buf);
        if (w != (s64)n) {
            err = errno ? errno : EIO;
            break;
        }
        pos += w;
        jboolean go = (*env)->CallBooleanMethod(env, cb, m_progress, (jlong)pos);
        if ((*env)->ExceptionCheck(env)) {
            (*env)->ExceptionClear(env);
            go = JNI_FALSE;
        }
        if (!go) {
            cancelled = 1;
            break;
        }
    }
    if (!buf) err = ENOMEM;
    free(buf);
    fclose(in);
    if (na) ntfs_attr_close(na);
    if (err || cancelled) {
        /* Remove the half-written file so the drive stays tidy. */
        ntfschar *uname = NULL;
        int ulen = to_ucs(env, name, &uname);
        ntfs_delete(vol, NULL, ni, dir, uname, (u8)ulen); /* closes ni and dir */
        free(uname);
        if (cancelled) {
            jclass ex = (*env)->FindClass(env, "java/lang/InterruptedException");
            (*env)->ThrowNew(env, ex, "Cancelled");
        } else {
            throw_io(env, err, "Could not copy to the drive");
        }
        return -1;
    }
    ntfs_inode_update_times(ni, NTFS_UPDATE_MCTIME);
    ntfs_inode_close_in_dir(ni, dir);
    ntfs_inode_close(dir);
    return ref;
}

/*
 * Renames and/or moves [name] in folder [srcDir] to [newName] in folder
 * [dstDir] (both may be the same folder). Works for non-empty folders too:
 * the new name is linked first, then the old one removed, as ntfs-3g's own
 * rename does. NTFS keeps no ".." entries, so nothing else needs fixing.
 */
JNIEXPORT void JNICALL FN(rename)(JNIEnv *env, jclass cls, jlong v, jlong srcDir, jstring name,
                                  jlong dstDir, jstring newName) {
    ntfs_volume *vol = (ntfs_volume *)(intptr_t)v;
    ntfschar *uname = NULL, *nname = NULL;
    int ulen = to_ucs(env, name, &uname);
    int nlen = to_ucs(env, newName, &nname);
    if (ulen <= 0 || nlen <= 0 || nlen > 255) {
        free(uname);
        free(nname);
        throw_io(env, EINVAL, "Invalid name");
        return;
    }
    ntfs_inode *dir = ntfs_inode_open(vol, (MFT_REF)srcDir);
    if (!dir) {
        int err = errno;
        free(uname);
        free(nname);
        throw_io(env, err, "Could not open folder");
        return;
    }
    u64 r = ntfs_inode_lookup_by_name(dir, uname, ulen);
    ntfs_inode *ni = r == (u64)-1 ? NULL : ntfs_inode_open(vol, MREF(r));
    if (!ni) {
        ntfs_inode_close(dir);
        free(uname);
        free(nname);
        throw_io(env, ENOENT, "Could not find the item");
        return;
    }
    ntfs_inode *dst = dstDir == srcDir ? dir : ntfs_inode_open(vol, (MFT_REF)dstDir);
    int err = 0;
    if (!dst) {
        err = errno ? errno : EIO;
    } else if (ntfs_inode_lookup_by_name(dst, nname, nlen) != (u64)-1) {
        err = EEXIST;
    } else if (ntfs_link(ni, dst, nname, (u8)nlen)) {
        err = errno ? errno : EIO;
    }
    if (dst && dst != dir) ntfs_inode_close(dst);
    if (err) {
        ntfs_inode_close(ni);
        ntfs_inode_close(dir);
        free(uname);
        free(nname);
        throw_io(env, err, "Could not rename");
        return;
    }
    /* Drop the old name; closes ni and dir. */
    int res = ntfs_delete(vol, NULL, ni, dir, uname, (u8)ulen);
    err = errno;
    free(uname);
    free(nname);
    if (res) throw_io(env, err, "Could not finish renaming");
}

/* Creates an empty file [name] in [dirRef]. Returns its MFT number. */
JNIEXPORT jlong JNICALL FN(newFile)(JNIEnv *env, jclass cls, jlong v, jlong dirRef, jstring name) {
    ntfs_inode *dir = NULL;
    ntfs_inode *ni = create(env, (ntfs_volume *)(intptr_t)v, dirRef, name, S_IFREG, &dir);
    if (!ni) return -1;
    jlong ref = (jlong)ni->mft_no;
    ntfs_inode_close_in_dir(ni, dir);
    ntfs_inode_close(dir);
    return ref;
}

/*
 * Copies file [srcRef] on the same drive into folder [dirRef] as [name].
 * Progress and cancelling work like writeFile.
 */
JNIEXPORT jlong JNICALL FN(copyFile)(JNIEnv *env, jclass cls, jlong v, jlong srcRef, jlong dirRef,
                                     jstring name, jobject cb) {
    ntfs_volume *vol = (ntfs_volume *)(intptr_t)v;
    ntfs_inode *src = ntfs_inode_open(vol, (MFT_REF)srcRef);
    if (!src) {
        throw_io(env, errno, "Could not open the file");
        return -1;
    }
    ntfs_attr *sa = ntfs_attr_open(src, AT_DATA, AT_UNNAMED, 0);
    if (!sa && errno != ENOENT) {
        int e = errno;
        ntfs_inode_close(src);
        throw_io(env, e, "Could not read the file");
        return -1;
    }
    s64 size = sa ? sa->data_size : 0;
    ntfs_inode *dir = NULL;
    ntfs_inode *ni = create(env, vol, dirRef, name, S_IFREG, &dir);
    if (!ni) {
        if (sa) ntfs_attr_close(sa);
        ntfs_inode_close(src);
        return -1;
    }
    jlong ref = (jlong)ni->mft_no;
    int err = 0, cancelled = 0;
    ntfs_attr *na = NULL;
    char *buf = NULL;
    if (size > 0) {
        na = ntfs_attr_open(ni, AT_DATA, AT_UNNAMED, 0);
        buf = malloc(CHUNK);
        if (!na) err = errno ? errno : EIO;
        else if (!buf) err = ENOMEM;
    }
    s64 pos = 0;
    while (!err && pos < size) {
        s64 want = size - pos < CHUNK ? size - pos : CHUNK;
        s64 n = ntfs_attr_pread(sa, pos, want, buf);
        if (n <= 0) {
            err = errno ? errno : EIO;
            break;
        }
        s64 w = ntfs_attr_pwrite(na, pos, n, buf);
        if (w != n) {
            err = errno ? errno : EIO;
            break;
        }
        pos += w;
        jboolean go = (*env)->CallBooleanMethod(env, cb, m_progress, (jlong)pos);
        if ((*env)->ExceptionCheck(env)) {
            (*env)->ExceptionClear(env);
            go = JNI_FALSE;
        }
        if (!go) {
            cancelled = 1;
            break;
        }
    }
    free(buf);
    if (na) ntfs_attr_close(na);
    if (sa) ntfs_attr_close(sa);
    ntfs_inode_close(src);
    if (err || cancelled) {
        ntfschar *uname = NULL;
        int ulen = to_ucs(env, name, &uname);
        ntfs_delete(vol, NULL, ni, dir, uname, (u8)ulen); /* closes ni and dir */
        free(uname);
        if (cancelled) {
            jclass ex = (*env)->FindClass(env, "java/lang/InterruptedException");
            (*env)->ThrowNew(env, ex, "Cancelled");
        } else {
            throw_io(env, err, "Could not copy on the drive");
        }
        return -1;
    }
    ntfs_inode_update_times(ni, NTFS_UPDATE_MCTIME);
    ntfs_inode_close_in_dir(ni, dir);
    ntfs_inode_close(dir);
    return ref;
}
