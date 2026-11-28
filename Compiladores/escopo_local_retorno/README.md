# Trabalho 2 — Escopo local e retorno de funções

Versão do compilador de C simplificado da UFMT desenvolvida como segunda etapa da implementação de funções. Esta pasta reaproveita integralmente o compilador da pasta [`tratamento_funcoes`](../tratamento_funcoes) e adiciona escopo local, tabela de símbolos local por ativação de função, retorno por `return`, compatibilidade de tipos no retorno e obrigatoriedade da função `main`.

[![C](https://img.shields.io/badge/C-gcc-A8B9CC?logo=c&logoColor=white)](https://gcc.gnu.org/)
[![NASM](https://img.shields.io/badge/NASM-x86--64-0C322C)](https://www.nasm.us/)
[![Disciplina](https://img.shields.io/badge/disciplina-Compiladores-6f42c1)](../)

## Objetivos

- separar as variáveis globais da Tabela de Símbolos Global (TSG) das variáveis locais da TSL;
- permitir shadowing: um nome local sobrepõe o global dentro da função;
- criar uma nova TSL a cada implementação/ativação da função, incluindo chamadas recursivas;
- registrar parâmetros como variáveis locais;
- reconhecer `return` e armazenar o valor retornado em `rax` antes de `jr`/`ret`;
- exigir pelo menos um `return` em toda função implementada;
- verificar tipos incompatíveis em atribuições, parâmetros e retornos;
- rejeitar função chamada mas não implementada;
- exigir uma implementação obrigatória de `int main(void)`.

## Estrutura

```text
escopo_local_retorno/
├── lex.c, lex.h            # léxico, incluindo palavra reservada return
├── synt.c, synt.h          # análise sintática, semântica e escopo
├── symbols.c, symbols.h    # TSG, TSL por função e TSF
├── gen.c, gen.h            # geração NASM x86-64
├── gen_macos.c             # definição de apoio para macOS
├── gen_win.c               # definição de apoio para Windows
├── struct_compiler.h       # tokens e estruturas
├── makefile                # compilação Linux/macOS/Windows
├── tst_lex.c               # teste isolado do léxico
└── testes/                 # programas válidos e casos de erro
```

## Modelo de símbolos

A tabela de funções possui o ponteiro `local_table`, inicialmente nulo no protótipo:

```c
type_symbol_table_entry params[MAX_PARAMS];
int n_params;
int implemented;
int called;
type_symbol_table_variables *local_table;
```

Quando a implementação é encontrada, `sym_local_push(func)` aloca uma TSL encadeada e registra nela os parâmetros e as declarações locais. A busca semântica usa `sym_find_visible(name, active_local)`: primeiro a TSL ativa, depois a TSG. Ao terminar a implementação, a ativação é removida. Como cada recursão aloca uma TSL encadeada separada, não há reutilização incorreta dos nomes locais em ativações aninhadas.

## Escopos e shadowing

Uma variável global pode ter o mesmo nome de uma variável local:

```c
int x;
int dobro(int x);

int main() begin
    x = 3;
    write dobro(4);
    return 0;
end

int dobro(int x) begin
    int y;
    y = x * 2;
    return y;
end
```

Dentro de `dobro`, `x` refere-se ao parâmetro local. Fora dela, `x` refere-se à TSG.

## Gramática acrescentada

```text
program       -> declarations begin statements end func_code
func_impl     -> type id '(' param_list ')' begin declarations statements end
statement     -> ... | return_stmt
return_stmt   -> return E ';'
call_expr     -> id '(' [ arg { ',' arg } ] ')'
value         -> id | NUM | CHAR_CONST | call_expr | '(' ... ')'
```

O retorno deve ser compatível com o tipo declarado da função:

- `int`/`char`: expressão inteira ou chamada que retorne inteiro;
- `float`: expressão inteira ou float, convertendo inteiro para float;
- `string`: não é aceito pelo retorno aritmético simplificado;
- expressões booleanas não são retornos válidos para os tipos numéricos.

## Convenção Assembly

Uma chamada funcional empilha seus argumentos, executa `call` por meio da macro `jal` e recebe o valor em `rax`. O resultado é convertido em um novo operando da pilha. Uma função gera o valor no topo da pilha e o comando `return` converte o topo em `rax` antes de `ret`/`jr`:

```nasm
_fn_soma:
	; corpo da função
	pop rax
	jr
```

Não há pilha específica por ativação dos parâmetros neste gerador didático; a TSL resolve os nomes no código fonte e seus nomes Assembly são únicos por função.

## Correções do gerador

- Variáveis locais e parâmetros usam `asm_name`, exclusivo por função.
- Chamadas usadas em expressões copiando cada argumento antes de `jal`/`call`.
- O ponto de entrada chama `_fn_main` e encerra depois do retorno.
- `return` gera `pop rax`, desvia ao fim da função e executa `jr`/`ret`.
- `write` aceita variável, string ou chamada funcional com retorno.

## Obrigações semânticas

O compilador aceita apenas um programa com:

1. protótipos antes do escopo principal;
2. função `main` declarada sem parâmetros e com tipo `int`;
3. implementação de `main`;
4. implementação da mesma assinatura definida no protótipo;
5. pelo menos um `return` em cada implementação;
6. implementação obrigatória para toda função chamada;
7. retorno compatível com o tipo da função;
8. variável usada somente após declaração local ou global;
9. atribuição aritmética compatível com o tipo da variável.

## Como compilar

No Linux, macOS ou ambiente com GCC:

```bash
gcc -c -g -Wall lex.c
gcc -c -g -Wall synt.c
gcc -c -g -Wall gen.c
gcc -c -g -Wall symbols.c
gcc -o compiler lex.o synt.o gen.o symbols.o -I.
```

No Windows, use um terminal com MinGW/GCC disponível:

```powershell
gcc -c -g -Wall lex.c
gcc -c -g -Wall synt.c
gcc -c -g -Wall gen.c
gcc -c -g -Wall symbols.c
gcc -o compiler.exe lex.o synt.o gen.o symbols.o -I.
```

Execução:

```bash
./compiler testes/exemplo.cc
./compiler -ts testes/exemplo.cc
```

A opção `-ts` imprime TSG, tabela de strings e TSF com o estado do ponteiro local.

## Testes previstos

- soma com valor de retorno;
- retorno usado em atribuição;
- chamada funcional dentro de expressão;
- parâmetro com nome igual a variável global;
- variável local com shadowing;
- recursão com TSL encadeada;
- ausência de `main`;
- `main` com parâmetros;
- tipo incompatível no `return`;
- função sem `return`;
- função prototipada mas não implementada;
- variável não declarada;
- atribuição incompatível.

## Resultado observado: recursão com variável local

O teste `testes/recursao_local.cc` implementa soma de 1 a `n`. A gramática aceita o teste e o Assembly usa posições fixas por nome de função/variável, sem pilha específica por ativação recursiva. Portanto, o teste documenta o comportamento observado da implementação atual; ativações recursivas não possuem isolamento completo das TSL em tempo de execução.

O resultado esperado em saída é `15`. Neste ambiente não foi possível executar o NASM; o Assembly gerado usa os símbolos fixos `fsoma__n`, `fsoma__n1` e `fsoma__r`, confirmando que ativações recursivas não têm isolamento em memória separado. Não foi feita correção dessa limitação.

---

[← Etapa anterior: tratamento de funções](../tratamento_funcoes) · [← Compiladores](../)
