# Trabalho 2 — Escopo local e retorno de funções

Versão do compilador de C simplificado da UFMT desenvolvida como segunda etapa da implementação de funções. Esta pasta reaproveita integralmente o compilador da pasta [`tratamento_funcoes`](../tratamento_funcoes) e adiciona escopo local, tabela de símbolos local por ativação de função, retorno por `return`, compatibilidade de tipos no retorno e obrigatoriedade da função `main`.

[![C](https://img.shields.io/badge/C-gcc-A8B9CC?logo=c&logoColor=white)](https://gcc.gnu.org/)
[![NASM](https://img.shields.io/badge/NASM-x86--64-0C322C)](https://www.nasm.us/)
[![Disciplina](https://img.shields.io/badge/disciplina-Compiladores-6f42c1)](../)

## Objetivos

- separar as variáveis globais da Tabela de Símbolos Global (TSG) das variáveis locais da TSL;
- permitir shadowing: um nome local sobrepõe o global dentro da função;
- criar a TSL ao entrar na implementação da função e removê-la ao sair;
- dar a cada ativação (inclusive recursiva) o seu próprio registro de ativação (frame) na pilha;
- registrar parâmetros como variáveis locais;
- reconhecer `return` e armazenar o valor retornado em `rax` antes de `jr`/`ret`;
- exigir que toda função execute um `return` em todos os caminhos;
- verificar tipos incompatíveis em atribuições, parâmetros e retornos;
- rejeitar toda função declarada (protótipo) e não implementada, chamada ou não;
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

Quando a implementação é encontrada, `sym_local_push(func)` aloca uma TSL encadeada e registra nela os parâmetros e as declarações locais. A busca semântica usa `sym_find_visible(name, active_local)`: primeiro a TSL ativa, depois a TSG. Ao terminar a implementação, a TSL é removida (`sym_local_pop`).

A TSL descreve o formato do registro de ativação: cada entrada recebe no campo `addr` o seu deslocamento em relação a `rbp`, e `asm_name` guarda o operando correspondente (`rbp-8`, `rbp+16`, ...). Em tempo de execução, cada chamada cria um frame novo com esse formato, então ativações recursivas não compartilham parâmetros nem locais. Só as variáveis da TSG continuam com rótulo fixo na seção `.data`.

| Símbolo | Onde fica | Exemplo |
|---|---|---|
| global (TSG) | rótulo em `.data` | `[x]` |
| parâmetro `i` de `n` | `[rbp + 16 + 8*(n-1-i)]` | `[rbp+16]` |
| local `int`/`float`/`char` | 8 bytes abaixo de `rbp` | `[rbp-8]` |
| local ou parâmetro `string` | buffer de 256 bytes no frame | `[rbp-264]` |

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

O modelo é o do MIPS (`$fp`/`$sp`), com `rbp` no papel de `$fp` e `rsp` no de `$sp`:

1. o chamador avalia e empilha os argumentos, da esquerda para a direita;
2. `jal` (macro para `call`) empilha o endereço de retorno e desvia;
3. o preâmbulo salva o `rbp` do chamador, aponta `rbp` para o novo frame e reserva os locais;
4. `return` deixa o valor em `rax` (equivalente a `$v0`) e desvia para o epílogo;
5. o epílogo descarta o frame, restaura `rbp` e executa `jr` (`ret`);
6. o chamador descarta os argumentos (`add rsp, 8*n`) e empilha `rax`, que vira operando da expressão; numa atribuição ele é gravado na variável (equivalente a `move $t0, $v0; sw $t0, offset($fp)`).

```nasm
_fn_fsoma:
	push rbp            ; preâmbulo
	mov rbp, rsp
	sub rsp, 16         ; n1 em [rbp-8], r em [rbp-16]
	...
	push qword [rbp-8]  ; argumento n1
	jal _fn_fsoma
	add rsp, 8          ; descarta o argumento
	push rax            ; valor de retorno
	pop rax
	mov [rbp-16], rax   ; r = fsoma(n1)
	...
	pop rax             ; return r
	jmp _fn_fsoma__end
_fn_fsoma__end:
	mov rsp, rbp        ; epílogo
	pop rbp
	jr
```

Como o resultado de cada chamada fica na pilha, chamadas aninhadas como `f(g(x))` funcionam: o valor de `g` vira o argumento de `f`. Floats trafegam com o mesmo padrão de bits em registradores inteiros e na pilha, e são convertidos com `movq xmm0, ...` quando necessário.

**Parâmetro `string`:** o chamador empilha apenas o endereço da string (constante, global ou local). No início da função, o preâmbulo copia a string para um buffer de 256 bytes no frame (`_rt_strcpy`). Assim cada ativação tem a sua cópia, como nos parâmetros numéricos, e alterações na função não afetam a variável do chamador.

## Correções do gerador

- Variáveis locais e parâmetros são acessados no frame da ativação (`[rbp-k]` / `[rbp+k]`).
- Chamadas empilham os argumentos antes de `jal`/`call` e os descartam depois.
- O ponto de entrada chama `_fn_main` e encerra depois do retorno.
- `return` gera `pop rax`, desvia ao fim da função e executa `jr`/`ret`.
- `write` aceita variável, string ou chamada funcional com retorno.

## Obrigações semânticas

O compilador aceita apenas um programa com:

1. protótipos antes do escopo principal;
2. função `main` declarada sem parâmetros e com tipo `int`;
3. implementação de `main`;
4. implementação da mesma assinatura definida no protótipo;
5. um `return` executado em todos os caminhos de cada implementação (ver abaixo);
6. implementação obrigatória para toda função declarada, mesmo que nunca seja chamada;
7. retorno compatível com o tipo da função;
8. variável usada somente após declaração local ou global;
9. atribuição aritmética compatível com o tipo da variável.

## Todos os caminhos retornam

Não basta existir um `return` no texto da função: o corpo precisa garantir que algum `return` seja executado. A análise é feita durante a análise sintática, com as regras:

- uma sequência de comandos (bloco) retorna se algum comando dela retorna;
- `return` retorna;
- `if`/`else` retorna se os dois ramos retornam;
- `if` sem `else` e `while` não garantem retorno (o bloco pode não ser executado);
- os demais comandos não retornam.

```c
int f(int n) begin
    if (n > 0) {
        return 1;
    }
end            /* erro: se n <= 0 a função termina sem return */
```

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

A opção `-ts` imprime a TSL de cada função quando a sua implementação termina de ser compilada (nome, tipo e operando `[rbp±k]` de cada parâmetro e local, além do espaço dos locais no frame) e, no fim, a TSG, a tabela de strings e a TSF.

## Testes

`make testes` compila todos os programas de `testes/` (devem ser aceitos) e de `testes/erros/` (devem ser rejeitados). `make executar` (ou `sh testes/rodar.sh`) monta com NASM, executa e compara a saída com o `.out` correspondente.

| Teste | Verifica | Saída esperada |
|---|---|---|
| `return_soma.cc` | valor de retorno usado em atribuição | `30` |
| `shadowing.cc` | `float x` local esconde o `int x` global, que não muda | `7`, `2.500000`, `2.500000`, `7` |
| `recursao_local.cc` | local usado depois da chamada recursiva | `15` |
| `fatorial.cc` | recursão simples | `120` |
| `fibonacci.cc` | recursão dupla (`fib(n - 1) + fib(n - 2)`) | `0 1 1 2 3 5 8 13 21 34 55` |
| `frame_ativacao.cc` | float, char e string locais, `read` em função, parâmetro string, chamadas aninhadas | ver `.out` |

Erros novos desta etapa (em `testes/erros/`):

| Teste | Mensagem |
|---|---|
| `proto_nunca_impl.cc` | protótipo sem implementação, mesmo sem chamada |
| `return_so_no_if.cc` | único `return` dentro de `if` sem `else` |
| `sem_return.cc` | função sem `return` |
| `atrib_func_float_em_int.cc` | `int x` recebendo o retorno de função `float` |
| `var_local_de_outra_funcao.cc` | `main` usando local de outra função |
| `retorno_incompativel.cc` | `return` float em função `int` |
| `sem_main.cc`, `main_com_params.cc`, `main_tipo_float.cc` | `main` ausente, com parâmetros ou com tipo diferente de `int` |
| `func_param_ja_declarado.cc` | parâmetro repetido na mesma lista |

## Recursão com variável local

O teste `testes/recursao_local.cc` implementa a soma de 1 a `n` e usa `r = r + n` depois da chamada recursiva. Como `n` está em `[rbp+16]` e `r` em `[rbp-16]` do frame de cada ativação, a chamada recursiva não sobrescreve os valores da anterior, e a saída esperada é `15`.

---

[← Etapa anterior: tratamento de funções](../tratamento_funcoes) · [← Compiladores](../)
