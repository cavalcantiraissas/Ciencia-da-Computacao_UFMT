#ifndef SBI_H
#define SBI_H

/* Retorno padrão de uma chamada SBI: a0 = erro, a1 = valor */
struct sbiret {
    long error;
    long value;
};

/* Extensão Base */
#define SBI_EXT_BASE              0x10
#define SBI_FID_GET_SPEC_VERSION  0
#define SBI_FID_GET_IMPL_ID       1

/* Extensão Timer ("TIME" em ASCII) */
#define SBI_EXT_TIME      0x54494D45
#define SBI_FID_SET_TIMER 0

struct sbiret sbi_call(long eid, long fid, long arg0, long arg1);
void sbi_set_timer(unsigned long stime_value);

#endif
