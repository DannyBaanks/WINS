#include <stdio.h>
extern int abi_pick(void);
int main(void) { printf("pick=%d\n", abi_pick()); return 0; }
