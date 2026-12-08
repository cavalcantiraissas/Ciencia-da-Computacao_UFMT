/**
 * @file symbols.h
 * @author Prof. Ivairton M. Santos - UFMT - Computacao
 * @brief Modulo do gerador da tabela de simbolos
 * @version 0.1
 * @date 2022-02-04
 */

#ifndef _SYMBOLS_H_
#define _SYMBOLS_H_

#include <stdio.h>
#include <string.h>

#include "struct_compiler.h"

#define MAX_SYMBOLS 4096
#define MAX_PARAMS 8
#define MAX_FUNCS 64
#define MAX_STRINGSZ 512
#define MAX_STRINGS 64
#define MAX_TOKSZ 256 

// Tamanho de cada valor no registro de ativacao (frame) de uma funcao
#define FRAME_SLOT 8 //int, float e char (e o endereco de um argumento string)

// Entrada da tabela de simbolos de variaveis
struct st_symbol_table_entry {
    int type;
    char name[MAX_TOKSZ];
    char asm_name[MAX_TOKSZ]; //operando Assembly: rotulo (TSG) ou "rbp-k"/"rbp+k" (TSL)
    int addr;                 //TSL: deslocamento em relacao a rbp (negativo: local, positivo: parametro)
};
typedef struct st_symbol_table_entry type_symbol_table_entry;

// Tabela de simbolos de variaveis
struct st_symbol_table_variables {
    type_symbol_table_entry variable[MAX_SYMBOLS];
    int n_variables;
    int frame_size;                           //TSL: bytes reservados para os locais no frame
    struct st_symbol_table_variables *next;
};
typedef struct st_symbol_table_variables type_symbol_table_variables;

// Entrada da tabela de simbolos de strings
struct st_sym_string_entry {
    char name[MAX_TOKSZ];
    char value[MAX_STRINGSZ];
};
typedef struct st_sym_string_entry type_symbol_table_string_entry;

// tabela de simbolos de strings
struct st_symbol_table_strings {
    type_symbol_table_string_entry string[MAX_SYMBOLS];
    int n_strings;
};
typedef struct st_symbol_table_strings type_symbol_table_string;

// Entrada da tabela de simbolos de funcoes (TSF)
struct st_symbol_func_entry {
    int type;                                   //tipo declarado (int, float, char ou string)
    char name[MAX_TOKSZ];                       //nome (id) da funcao
    char label[MAX_TOKSZ];                      //label da funcao no codigo gerado (destino do jal)
    type_symbol_table_entry params[MAX_PARAMS]; //parametros (tipo e nome), na ordem do prototipo
    int n_params;                               //quantidade de parametros
    int implemented;                            //true depois que o codigo da funcao foi reconhecido
    int called;                                 //true se a funcao foi chamada em algum ponto do codigo
    type_symbol_table_variables *local_table;   /* TSL de uma implementacao ativa */
};
typedef struct st_symbol_func_entry type_symbol_table_func_entry;

// Tabela de simbolos de funcoes (TSF)
struct st_symbol_table_func {
    type_symbol_table_func_entry func[MAX_FUNCS];
    int n_funcs;
};
typedef struct st_symbol_table_func type_symbol_table_func;


// Prototipos
//Manipulacao da TS de variaveis
type_symbol_table_entry *sym_find(char *s, type_symbol_table_variables *stv);
type_symbol_table_entry *sym_declare(char *name, int type, int addr, type_symbol_table_variables *stv);
type_symbol_table_entry *sym_declare_local(char *name, int type, type_symbol_table_variables *stv);
type_symbol_table_entry *sym_declare_param(char *name, int type, int offset, type_symbol_table_variables *stv);
//Manipulacao da TS de strings
type_symbol_table_string_entry *sym_string_find(char *s);
type_symbol_table_string_entry *sym_string_declare(char *s);
//Manipulacao da TS de funcoes (TSF)
type_symbol_table_func_entry *sym_func_find(char *name);
type_symbol_table_func_entry *sym_func_declare(char *name, int type, type_symbol_table_entry params[MAX_PARAMS], int n_params);

void initSymbolTableVariables(type_symbol_table_variables *stv);
void initSymbolTableString();
void initSymbolTableFunc();

//Funcoes destinadas a DEBUG
void printSTVariables(type_symbol_table_variables *stv);
void printSTString();
void printSTFunc();
void printSTLocal(type_symbol_table_func_entry *func, type_symbol_table_variables *stv);

// Busca na TSL ativa e, se nao houver, na TSG
type_symbol_table_entry *sym_find_visible(char *name, type_symbol_table_variables *local);
// Cria uma nova ativacao de TSL para chamadas recursivas
type_symbol_table_variables *sym_local_push(type_symbol_table_func_entry *func);
void sym_local_pop(type_symbol_table_func_entry *func);

#endif //_SYMBOLS_H_