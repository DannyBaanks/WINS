#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>

static volatile sig_atomic_t got;
static volatile int seen_signo;
static volatile int seen_code;
static volatile int seen_pid;

static void handler(int sig, siginfo_t *si, void *ctx) {
    (void)sig; (void)ctx;
    got++;
    seen_signo = si->si_signo;
    seen_code = si->si_code;
    seen_pid = si->si_pid;
}

int main(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_sigaction = handler;
    sa.sa_flags = SA_SIGINFO;
    sigemptyset(&sa.sa_mask);

    int ok = 1;
    if (sigaction(SIGUSR1, &sa, NULL) != 0) { printf("sigaction SIGUSR1 failed\n"); return 1; }
    if (sigaction(SIGURG, &sa, NULL) != 0) { printf("sigaction SIGURG failed\n"); return 1; }

    got = 0;
    kill(getpid(), SIGUSR1);
    ok &= (got == 1);
    ok &= (seen_signo == SIGUSR1);
    ok &= (seen_code == SI_USER || seen_code == 0);
    ok &= (seen_pid == getpid());

    got = 0;
    kill(getpid(), SIGURG);
    ok &= (got == 1 && seen_signo == SIGURG);

    sigset_t set, old;
    sigemptyset(&set);
    sigaddset(&set, SIGUSR1);
    got = 0;
    ok &= sigprocmask(SIG_BLOCK, &set, &old) == 0;
    kill(getpid(), SIGUSR1);
    ok &= (got == 0);
    ok &= sigprocmask(SIG_SETMASK, &old, NULL) == 0;
    ok &= (got == 1);

    printf("abi_signal ok=%d urg=%d usr1=%d si_code=%d blocked_ok=%d\n",
           ok, SIGURG, SIGUSR1, seen_code, got == 1);
    return ok ? 0 : 1;
}
