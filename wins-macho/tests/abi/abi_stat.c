#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/stat.h>
#include <dirent.h>

static int fail;
#define CHECK(c) do { if (!(c)) { printf("check failed: %s\n", #c); fail = 1; } } while (0)

int main(void) {
    const char *path = "/tmp/wins-abi-stat.txt";
    const char *link = "/tmp/wins-abi-link.txt";
    unlink(path); unlink(link);

    int fd = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0640);
    CHECK(fd >= 0);
    if (fd < 0) { printf("abi_stat ok=0 errno=%d\n", errno); return 1; }
    CHECK(write(fd, "hello", 5) == 5);
    CHECK(close(fd) == 0);

    struct stat st;
    CHECK(stat(path, &st) == 0);
    CHECK(sizeof(struct stat) == 144);
    CHECK(st.st_size == 5);
    CHECK((st.st_mode & S_IFMT) == S_IFREG);
    CHECK(st.st_nlink >= 1);
    CHECK(st.st_ino > 0);
    CHECK(st.st_atimespec.tv_sec > 0 && st.st_mtimespec.tv_sec > 0 && st.st_ctimespec.tv_sec > 0);
    CHECK(st.st_birthtimespec.tv_sec > 0);
    CHECK((st.st_mode & 0777) == 0640);

    fd = open(path, O_RDONLY);
    struct stat st2;
    CHECK(fd >= 0 && fstat(fd, &st2) == 0);
    if (fd >= 0) close(fd);
    CHECK(st2.st_ino == st.st_ino && st2.st_size == st.st_size);

    CHECK(symlink(path, link) == 0);
    struct stat lst;
    CHECK(lstat(link, &lst) == 0 && S_ISLNK(lst.st_mode));
    CHECK(stat(link, &lst) == 0 && S_ISREG(lst.st_mode));

    DIR *d = opendir("/tmp");
    CHECK(d != NULL);
    int found = 0;
    unsigned namlen = 0;
    if (d) {
        struct dirent *e;
        while ((e = readdir(d)) != NULL) {
            if (strcmp(e->d_name, "wins-abi-stat.txt") == 0) {
                found = 1;
                namlen = e->d_namlen;
                CHECK(e->d_namlen == (unsigned short)strlen(e->d_name));
                CHECK(e->d_type == DT_REG);
            }
        }
        closedir(d);
    }
    CHECK(found);

    unlink(path); unlink(link);
    printf("abi_stat ok=%d size=%lld mode=%o btime=%lld namlen=%u\n",
           !fail, (long long)st.st_size, (unsigned)(st.st_mode & S_IFMT),
           (long long)st.st_birthtimespec.tv_sec, namlen);
    return fail ? 1 : 0;
}
