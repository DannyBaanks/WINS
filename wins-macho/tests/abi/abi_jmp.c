#include <stdio.h>
#include <signal.h>
#include <setjmp.h>

static jmp_buf jb;
static int depth;

static void jump(int v) {
    depth++;
    longjmp(jb, v);
}

int main(void) {
    int ok = 1;

    /* setjmp/longjmp: value 0 comes back as 1. */
    int r = setjmp(jb);
    if (r == 0) { jump(7); ok = 0; }
    else ok &= (r == 7 && depth == 1);

    r = setjmp(jb);
    if (r == 0) longjmp(jb, 0);
    ok &= (r == 1);

    sigjmp_buf sj;
    int s = sigsetjmp(sj, 0);
    if (s == 0) siglongjmp(sj, 42);
    ok &= (s == 42);
    ok &= (sizeof(jmp_buf) == 148);
    ok &= (sizeof(sigjmp_buf) == 152);

    /* sigsetjmp(env, 1) saves the mask; siglongjmp must restore it. */
    sigset_t block, old, cur;
    sigemptyset(&block);
    sigaddset(&block, SIGUSR1);
    ok &= sigprocmask(SIG_BLOCK, &block, &old) == 0;

    int m = sigsetjmp(sj, 1);
    if (m == 0) {
        sigprocmask(SIG_UNBLOCK, &block, NULL);
        siglongjmp(sj, 42);
    }
    sigprocmask(SIG_BLOCK, NULL, &cur);
    int mask_restored = (m == 42) && (sigismember(&cur, SIGUSR1) == 1);
    sigprocmask(SIG_SETMASK, &old, NULL);

    /* savemask == 0 must leave the mask alone. */
    sigprocmask(SIG_BLOCK, &block, &old);
    int n = sigsetjmp(sj, 0);
    if (n == 0) {
        sigprocmask(SIG_UNBLOCK, &block, NULL);
        siglongjmp(sj, 7);
    }
    sigprocmask(SIG_BLOCK, NULL, &cur);
    int mask_ignored = (n == 7) && (sigismember(&cur, SIGUSR1) == 0);
    sigprocmask(SIG_SETMASK, &old, NULL);

    ok &= mask_restored && mask_ignored;

    printf("abi_jmp ok=%d ret=%d sigret=%d jmpsize=%zu sigjmpsize=%zu mask=%d nomask=%d\n",
           ok, r, s, sizeof(jmp_buf), sizeof(sigjmp_buf), mask_restored, mask_ignored);
    return ok ? 0 : 1;
}
