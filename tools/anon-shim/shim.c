/* LD_PRELOAD for GTA6/DexNom under Wine (local experiment).
 * 1. amdgpu userptr: drop libdrm's ANONONLY so shared (memfd) pages import.
 * 2. Better: a userptr over a memfd mapping becomes a udmabuf of those pages,
 *    imported as a dma-buf: pinned once, so the kernel stops walking every page
 *    of it at each submission (hmm_range_fault in amdgpu_cs_parser_bos).
 *    memfd_create gets MFD_ALLOW_SEALING (in wineserver too) so F_SEAL_SHRINK
 *    can be set, which udmabuf requires. ANON_SHIM_UDMABUF=0: step 2 off. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <pthread.h>
#include <sys/mman.h>
#include <errno.h>
#include <sys/stat.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <linux/udmabuf.h>
#include <libdrm/amdgpu_drm.h>
#include <drm/drm.h>

static int (*real_ioctl)(int, unsigned long, ...);
static void *(*real_mmap)(void *, size_t, int, int, int, off_t);
static int (*real_memfd)(const char *, unsigned int);

/* memfds seen in shared mmaps: one dup'd fd per inode. Which memfd and offset an
 * address shows is read from /proc/self/maps when an import asks (rare). */
struct ifd { uint64_t ino; int fd; };
static struct ifd fds[8192]; static size_t nfds;
static pthread_mutex_t lk = PTHREAD_MUTEX_INITIALIZER;
static int udma = -2;

static int on(void) {
  static int v = -1;
  if (v < 0) { const char *e = getenv("ANON_SHIM_UDMABUF"); v = !(e && *e == '0'); }
  return v;
}

int memfd_create(const char *name, unsigned int flags) {
  if (!real_memfd) real_memfd = dlsym(RTLD_NEXT, "memfd_create");
  return real_memfd(name, flags | MFD_ALLOW_SEALING);
}

static int fd_of(uint64_t ino) {
  for (size_t k = 0; k < nfds; k++) if (fds[k].ino == ino) return fds[k].fd;
  return -1;
}

static void note(int fd) {
  struct stat st;
  if (fstat(fd, &st)) return;
  pthread_mutex_lock(&lk);
  if (fd_of(st.st_ino) < 0 && nfds < 8192 && fcntl(fd, F_GET_SEALS) >= 0) {
    int d = fcntl(fd, F_DUPFD_CLOEXEC, 1000);
    if (d >= 0) { fds[nfds].ino = st.st_ino; fds[nfds].fd = d; nfds++; }
  }
  pthread_mutex_unlock(&lk);
}

/* 3. ANON_SHIM_MEMFD=<MB> (off by default): private anonymous mappings of at least
 *    that many MB (Wine's reservations for title memory) are made shared mappings of
 *    a memfd of their own, so the GPU's imports of them take the udmabuf path above.
 *    A later fixed anonymous mapping or munmap over part of one (Wine decommitting or
 *    releasing) punches that part out of the memfd so its pages are freed. */
struct conv { uintptr_t a, e; int fd; };
static struct conv convs[4096]; static size_t nconv;
static int (*real_munmap)(void *, size_t);

static size_t memfd_min(void) {
  static long v = -1;
  if (v < 0) { const char *e = getenv("ANON_SHIM_MEMFD"); v = e ? atol(e) : 0; }
  return (size_t)v << 20;
}

static size_t memfd_max(void) {
  static long v = -1;
  if (v < 0) { const char *e = getenv("ANON_SHIM_MEMFD_MAX"); v = e ? atol(e) : 4096; }
  return (size_t)v << 20;
}

/* Frees the converted pages under [a, e) (they are about to be replaced or unmapped). */
static void punch(uintptr_t a, uintptr_t e) {
  pthread_mutex_lock(&lk);
  for (size_t k = 0; k < nconv; k++) {
    uintptr_t s = a > convs[k].a ? a : convs[k].a, t = e < convs[k].e ? e : convs[k].e;
    if (s >= t) continue;
    fallocate(convs[k].fd, FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE, (off_t)(s - convs[k].a), (off_t)(t - s));
    if (s == convs[k].a && t == convs[k].e) { convs[k] = convs[--nconv]; k--; }
  }
  pthread_mutex_unlock(&lk);
}

void *mmap(void *addr, size_t len, int prot, int flags, int fd, off_t off) {
  if (!real_mmap) real_mmap = dlsym(RTLD_NEXT, "mmap");
  size_t min = memfd_min();
  if (min && fd < 0 && (flags & MAP_ANONYMOUS)) {
    if (flags & MAP_FIXED) punch((uintptr_t)addr, (uintptr_t)addr + len);
    if ((flags & MAP_PRIVATE) && len >= min && len <= memfd_max() && !(prot & PROT_EXEC) && (prot != PROT_NONE || getenv("ANON_SHIM_MEMFD_NONE")) && nconv < 4096) {
      int m = memfd_create("title", MFD_CLOEXEC);
      if (m >= 0 && ftruncate(m, (off_t)len) == 0) {
        int fl = (flags & ~(MAP_PRIVATE | MAP_ANONYMOUS)) | MAP_SHARED;
        void *r = real_mmap(addr, len, prot, fl, m, 0);
        if (r != MAP_FAILED) {
          int d = fcntl(m, F_DUPFD_CLOEXEC, 1000);
          close(m);
          if (d >= 0) {
            note(d);
            pthread_mutex_lock(&lk);
            convs[nconv].a = (uintptr_t)r; convs[nconv].e = (uintptr_t)r + len; convs[nconv].fd = d; nconv++;
            pthread_mutex_unlock(&lk);
          }
          static unsigned long n, bytes; n++; bytes += len;
          if (getenv("ANON_SHIM_SAY") && (n <= 8 || (n & (n - 1)) == 0)) {
            char b[128]; int l = snprintf(b, sizeof b, "anon-shim: memfd mapping #%lu %zuM (total %luM)\n", n, len >> 20, bytes >> 20);
            write(2, b, l);
          }
          return r;
        }
      }
      if (m >= 0) close(m);
    }
  }
  void *r = real_mmap(addr, len, prot, flags, fd, off);
  if (r != MAP_FAILED && fd >= 0 && (flags & MAP_SHARED) && on()) note(fd);
  return r;
}
void *mmap64(void *addr, size_t len, int prot, int flags, int fd, off_t off) __attribute__((alias("mmap")));

int munmap(void *addr, size_t len) {
  if (!real_munmap) real_munmap = dlsym(RTLD_NEXT, "munmap");
  if (memfd_min()) punch((uintptr_t)addr, (uintptr_t)addr + len);
  return real_munmap(addr, len);
}

/* The vma holding [p, e): its memfd's fd and the file offset of p. */
static int find(uintptr_t p, uintptr_t e, int *mfd, off_t *off) {
  int f = open("/proc/self/maps", O_RDONLY | O_CLOEXEC);
  if (f < 0) return -1;
  static char buf[1 << 16]; char line[512]; size_t ll = 0; ssize_t n; int found = -1;
  while (found < 0 && (n = read(f, buf, sizeof buf)) > 0) {
    for (ssize_t i = 0; i < n && found < 0; i++) {
      if (buf[i] != '\n') { if (ll < sizeof line - 1) line[ll++] = buf[i]; continue; }
      line[ll] = 0; ll = 0;
      unsigned long a, b, o, ino; char perms[8]; unsigned dmaj, dmin;
      if (sscanf(line, "%lx-%lx %7s %lx %x:%x %lu", &a, &b, perms, &o, &dmaj, &dmin, &ino) != 7) continue;
      if (p < a || p >= b) continue;
      found = 0;
      if (e > b || perms[3] != 's') break;
      pthread_mutex_lock(&lk); int d = fd_of(ino); pthread_mutex_unlock(&lk);
      if (d < 0) break;
      *mfd = d; *off = (off_t)(o + (p - a)); found = 1;
    }
  }
  close(f);
  return found == 1 ? 0 : -1;
}

/* udmabuf + prime import for [p, p+size) if it lies in one memfd mapping. */
static int try_udmabuf(int drm, struct drm_amdgpu_gem_userptr *u) {
  int mfd = -1; off_t off = 0;
  if (find(u->addr, u->addr + u->size, &mfd, &off)) return -1;
  if (udma == -2) udma = open("/dev/udmabuf", O_RDWR | O_CLOEXEC);
  if (udma < 0) return -1;
  fcntl(mfd, F_ADD_SEALS, F_SEAL_SHRINK);
  struct udmabuf_create c = { .memfd = (uint32_t)mfd, .flags = UDMABUF_FLAGS_CLOEXEC, .offset = (uint64_t)off, .size = u->size };
  int dmabuf = real_ioctl(udma, UDMABUF_CREATE, &c);
  if (dmabuf < 0) return -1;
  struct drm_prime_handle h = { .fd = dmabuf };
  int r = real_ioctl(drm, DRM_IOCTL_PRIME_FD_TO_HANDLE, &h);
  close(dmabuf);
  if (r) return -1;
  u->handle = h.handle;
  static int said; if (!said++ && getenv("ANON_SHIM_SAY")) write(2, "anon-shim: udmabuf import\n", 27);
  return 0;
}

int ioctl(int fd, unsigned long req, ...) {
  if (!real_ioctl) real_ioctl = dlsym(RTLD_NEXT, "ioctl");
  va_list ap; va_start(ap, req); void *arg = va_arg(ap, void *); va_end(ap);
  if (req == DRM_IOWR(DRM_COMMAND_BASE + DRM_AMDGPU_GEM_USERPTR, struct drm_amdgpu_gem_userptr)) {
    struct drm_amdgpu_gem_userptr *u = arg;
    if (on() && try_udmabuf(fd, u) == 0) return 0;
    /* Private memory: made of huge pages now (MADV_COLLAPSE, kernel 6.1+), so the
     * kernel's walk at every submission takes one step per 2 MB, not 512.
     * ANON_SHIM_COLLAPSE=0: off. */
    { const char *c = getenv("ANON_SHIM_COLLAPSE"); if (!c || *c != '0') {
        uintptr_t a0 = (u->addr + 0x1fffff) & ~(uintptr_t)0x1fffff, a1 = (u->addr + u->size) & ~(uintptr_t)0x1fffff;
        if (a1 > a0) {
          madvise((void *)a0, a1 - a0, MADV_HUGEPAGE);
          int r = madvise((void *)a0, a1 - a0, 25 /* MADV_COLLAPSE */);
          static unsigned long ok, bad; if (r == 0) ok++; else bad++;
          if (getenv("ANON_SHIM_SAY") && ((ok + bad) & (ok + bad - 1)) == 0) {
            char b[96]; int l = snprintf(b, sizeof b, "anon-shim: collapse ok=%lu failed=%lu (errno %d)\n", ok, bad, r ? errno : 0);
            write(2, b, l);
          }
        } } }
    /* ANON_SHIM_SAY=1: what stays a userptr (walked by the kernel at every submission) */
    if (getenv("ANON_SHIM_SAY")) {
      static unsigned long n, bytes; n++; bytes += u->size;
      if (n <= 32 || (n & (n - 1)) == 0) {
        char b[160]; int l = snprintf(b, sizeof b, "anon-shim: userptr #%lu addr=%#llx size=%lluK total=%luM\n",
          n, (unsigned long long)u->addr, (unsigned long long)u->size >> 10, bytes >> 20);
        write(2, b, l);
      }
    }
    /* private memory the GPU imports: huge pages (the kernel walks it every submission) */
    { const char *e = getenv("ANON_SHIM_NOTHP"); if (e && *e == '2') {
        uintptr_t a0 = (u->addr + 0x1fffff) & ~(uintptr_t)0x1fffff, a1 = (u->addr + u->size) & ~(uintptr_t)0x1fffff;
        if (a1 > a0) { madvise((void *)a0, a1 - a0, MADV_HUGEPAGE); } } }
    if (u->flags & AMDGPU_GEM_USERPTR_ANONONLY) {
      uint32_t f = u->flags;
      u->flags &= ~AMDGPU_GEM_USERPTR_ANONONLY;
      int r = real_ioctl(fd, req, arg);
      if (r) { u->flags = f; r = real_ioctl(fd, req, arg); }
      return r;
    }
  }
  return real_ioctl(fd, req, arg);
}

/* ANON_SHIM_NOTHP=1: no transparent huge pages for this process and its children
 * (XCL touches small parts of huge reservations: with THP "always" it ran out of RAM). */
__attribute__((constructor)) static void shim_init(void) {
  const char *e = getenv("ANON_SHIM_NOTHP");
  /* 2: huge pages only where madvise asks (the GPU imports below) - kernel 6.18+. */
  if (e && *e == '2' && prctl(PR_SET_THP_DISABLE, 1, 1 << 1 /* PR_THP_DISABLE_EXCEPT_ADVISED */, 0, 0) == 0) return;
  if (e && (*e == '1' || *e == '2')) prctl(PR_SET_THP_DISABLE, 1, 0, 0, 0);
}
