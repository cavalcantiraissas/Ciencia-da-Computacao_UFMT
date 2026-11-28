/*
 * contador_malloc.c — usado SOMENTE nos testes (não faz parte da entrega).
 *
 * No binário de teste, as chamadas a malloc/free feitas por lista.S são
 * renomeadas (objcopy --redefine-sym) para teste_malloc/teste_free.
 * Assim contamos exatamente os malloc/free da lista (e não os internos da
 * libc) e podemos simular falha do malloc com a variável de ambiente
 * FALHAR_APOS=N (os N primeiros malloc funcionam, os seguintes retornam NULL).
 */
#include <stdio.h>
#include <stdlib.h>

static int n_malloc = 0, n_free = 0, limite = -1;

void *teste_malloc(size_t tam) {
    if (limite >= 0 && n_malloc >= limite) return NULL;   /* falha simulada */
    void *p = malloc(tam);
    if (p) n_malloc++;
    return p;
}

void teste_free(void *p) {
    if (p) n_free++;
    free(p);
}

__attribute__((constructor)) static void inicio(void) {
    char *e = getenv("FALHAR_APOS");
    if (e) limite = atoi(e);
}

__attribute__((destructor)) static void fim(void) {
    printf("[contador] malloc com sucesso = %d, free = %d -> %s\n",
           n_malloc, n_free, n_malloc == n_free ? "SEM VAZAMENTO" : "VAZAMENTO!");
}
