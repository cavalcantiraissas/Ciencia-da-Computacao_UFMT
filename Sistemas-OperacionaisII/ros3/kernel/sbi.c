#include "sbi.h"

/*
 * Convenção da SBI: a7 = EID (extensão), a6 = FID (função),
 * a0..a5 = argumentos; o ecall sobe para o OpenSBI em modo M.
 */
struct sbiret sbi_call(long eid, long fid, long arg0, long arg1)
{
    register long a0 __asm__("a0") = arg0;
    register long a1 __asm__("a1") = arg1;
    register long a6 __asm__("a6") = fid;
    register long a7 __asm__("a7") = eid;

    __asm__ volatile("ecall"
                     : "+r"(a0), "+r"(a1)
                     : "r"(a6), "r"(a7)
                     : "memory");

    struct sbiret ret = { a0, a1 };
    return ret;
}

void sbi_set_timer(unsigned long stime_value)
{
    sbi_call(SBI_EXT_TIME, SBI_FID_SET_TIMER, (long)stime_value, 0);
}
