#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <sys/event.h>
#include <sys/time.h>

int main(void) {
    int ok = 1;
    int ls = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in a;
    memset(&a, 0, sizeof a);
    a.sin_len = sizeof a;
    a.sin_family = AF_INET;
    a.sin_port = 0;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    ok &= (bind(ls, (struct sockaddr *)&a, sizeof a) == 0);
    ok &= (listen(ls, 1) == 0);
    socklen_t alen = sizeof a;
    ok &= (getsockname(ls, (struct sockaddr *)&a, &alen) == 0);
    ok &= (a.sin_len == sizeof a && a.sin_family == AF_INET && ntohs(a.sin_port) != 0);
    int port = ntohs(a.sin_port);

    int c = socket(AF_INET, SOCK_STREAM, 0);
    ok &= (connect(c, (struct sockaddr *)&a, sizeof a) == 0);
    int s = accept(ls, NULL, NULL);
    ok &= (s >= 0);

    int type = 0;
    socklen_t tl = sizeof type;
    ok &= (getsockopt(s, SOL_SOCKET, SO_TYPE, &type, &tl) == 0 && type == SOCK_STREAM);
    int err = -1;
    socklen_t el = sizeof err;
    ok &= (getsockopt(s, SOL_SOCKET, SO_ERROR, &err, &el) == 0 && err == 0);

    int kq = kqueue();
    struct kevent ch, ev;
    EV_SET(&ch, s, EVFILT_READ, EV_ADD | EV_ONESHOT, 0, 0, (void *)0x1234);
    ok &= (kevent(kq, &ch, 1, NULL, 0, NULL) == 0);
    ok &= (send(c, "x", 1, 0) == 1);
    struct timespec ts;
    ts.tv_sec = 5;
    ts.tv_nsec = 0;
    int n = kevent(kq, NULL, 0, &ev, 1, &ts);
    ok &= (n == 1 && ev.filter == EVFILT_READ && ev.udata == (void *)0x1234);

    close(s); close(c); close(ls); close(kq);
    printf("abi_socket ok=%d port=%d type=%d kn=%d udata=%d\n",
           ok, port, type, n, ev.udata == (void *)0x1234);
    return ok ? 0 : 1;
}
