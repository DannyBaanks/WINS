#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>

static int fail;
static void expect(const char *what, int got, int want) {
    if (got != want) { printf("  %s: got %d want %d\n", what, got, want); fail = 1; }
}

int main(void) {
    int e = 0;

    int fd = open("/definitely-missing-wins-abi", O_RDONLY);
    e = errno;
    expect("open ENOENT", fd < 0 ? e : -1, ENOENT);

    int p[2];
    if (pipe(p) == 0) {
        fcntl(p[0], F_SETFL, O_NONBLOCK);
        char c;
        ssize_t n = read(p[0], &c, 1);
        e = errno;
        expect("read EAGAIN", n < 0 ? e : -1, EAGAIN);
        close(p[0]); close(p[1]);
    } else fail = 1;

    int ls = socket(AF_INET, SOCK_STREAM, 0);
    if (ls >= 0) {
        struct sockaddr_in a;
        memset(&a, 0, sizeof a);
        a.sin_len = sizeof a;
        a.sin_family = AF_INET;
        a.sin_port = 0;
        a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        bind(ls, (struct sockaddr *)&a, sizeof a);
        socklen_t alen = sizeof a;
        getsockname(ls, (struct sockaddr *)&a, &alen);
        int port = ntohs(a.sin_port);
        close(ls);

        int c = socket(AF_INET, SOCK_STREAM, 0);
        struct sockaddr_in b;
        memset(&b, 0, sizeof b);
        b.sin_len = sizeof b;
        b.sin_family = AF_INET;
        b.sin_port = htons((unsigned short)port);
        b.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        int r = connect(c, (struct sockaddr *)&b, sizeof b);
        e = errno;
        expect("connect ECONNREFUSED", r < 0 ? e : -1, ECONNREFUSED);
        close(c);
    } else fail = 1;

    const char *exist = "/tmp/wins-abi-excl";
    unlink(exist);
    int x = open(exist, O_CREAT | O_EXCL | O_WRONLY, 0600);
    int y = open(exist, O_CREAT | O_EXCL | O_WRONLY, 0600);
    e = errno;
    expect("open EEXIST", y < 0 ? e : -1, EEXIST);
    if (x >= 0) close(x);
    unlink(exist);

    e = 0;
    ssize_t bad = read(-1, (char[1]){0}, 1);
    e = errno;
    expect("read EBADF", bad < 0 ? e : -1, EBADF);

    printf("abi_errno ok=%d enoent=%d eagain=%d refused=%d eexist=%d ebadf=%d\n",
           !fail, ENOENT, EAGAIN, ECONNREFUSED, EEXIST, EBADF);
    return fail ? 1 : 0;
}
