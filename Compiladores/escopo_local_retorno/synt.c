/**
 * @file synt.c
 * @author Prof. Ivairton M. Santos - UFMT - Computacao
 * @brief Codificacao do modulo do analisador sintatico
 * @version 0.5
 * @date 2022-02-04
 *
 */

// Inclusao do cabecalho
#include "synt.h"
#include <stdarg.h>

/*
 * Visao geral
 * -----------
 * O compilador faz uma unica passada sobre o codigo fonte. O sintatico eh
 * quem comanda: ele pede tokens ao lexico (getToken) e, enquanto reconhece
 * cada construcao da gramatica, ja faz as verificacoes semanticas (tipos,
 * variaveis declaradas, regras das funcoes) e chama o gerador para escrever
 * o Assembly correspondente. Isso eh a traducao dirigida pela sintaxe.
 *
 * O analisador eh descendente recursivo preditivo: cada nao terminal da
 * gramatica (ver synt.h) virou uma funcao, e a escolha da regra eh feita
 * olhando apenas o proximo token (lookahead), como numa gramatica LL(1).
 *
 * Fluxo: main() -> program() -> declarations / statements / funcCode.
 * As tabelas de simbolos ficam em symbols.c e o gerador em gen.c.
 */

// Variaveis globais
type_token *lookahead; //proximo token da entrada, ainda nao consumido
int n_errors = 0; //Quantidade de erros encontrados na compilacao
int in_function = false; //true dentro do corpo de uma funcao: declaracoes vao para a TSL
int print_tables = false; //opcao -ts: imprime as tabelas de simbolos (DEBUG)
type_symbol_table_variables *active_local = NULL; //TSL da funcao em compilacao (NULL fora de funcao)
type_symbol_table_func_entry *active_func = NULL; //funcao em compilacao (usada pelo return)
int active_function_has_return = false; //existe algum return no texto da funcao?
//true se o ultimo comando (ou bloco) reconhecido garante a execucao de um
//return em todos os caminhos (ver statements, ifStmt e whileStmt)
int stmt_returns = false;
char active_function_end_label[MAX_CHAR];
extern type_symbol_table_variables global_symbol_table_variables;
extern type_symbol_table_string symbol_table_string;
extern type_symbol_table_func symbol_table_func;
extern char output_file_name[FILENAME_MAX];
extern FILE *output_file;

/**
 * @brief Emite uma mensagem de erro e contabiliza o erro
 *
 * @param fmt formato no padrao printf (sem o '\n' final)
 */
void error(const char *fmt, ...) {
    va_list args;
    printf("[ERRO] ");
    va_start(args, fmt);
    vprintf(fmt, args);
    va_end(args);
    printf("\n");
    n_errors++;
}

/**
 * @brief Devolve uma descricao legivel do token, usada nas mensagens de erro
 *
 * @param token_tag (int) codigo do token
 * @return const char* descricao
 */
const char *tagName(int token_tag) {
    static char name[16];
    switch (token_tag) {
        case ID:        return "identificador";
        case NUM:       return "numero";
        case BEGIN:     return "'{' (ou 'begin')";
        case END:       return "'}' (ou 'end')";
        case ENDTOKEN:  return "fim de arquivo";
        default:
            if (token_tag > 0 && token_tag < 256) {
                sprintf(name, "'%c'", token_tag);
                return name;
            }
            sprintf(name, "token %d", token_tag);
            return name;
    }
}

/**
 * @brief Devolve o lexema do token atual (lookahead), usado nas mensagens de erro
 *
 * @return const char* lexema ou "fim de arquivo"
 */
const char *currentLexeme(void) {
    if (lookahead->tag == ENDTOKEN)
        return "fim de arquivo";
    return lookahead->lexema;
}

/**
 * @brief Verifica se o proximo caracter (a frente) na cadeia eh o esperado.
 * Se for, consome o token e ja le o seguinte; eh a unica forma de avancar
 * na entrada, por isso todas as regras usam match para os terminais.
 *
 * @param token_tag (int) codigo do token a ser verificado
 * @return int true/false
 */
int match(int token_tag) {
    if ( lookahead->tag == token_tag ) {
        free(lookahead);
        lookahead = getToken(); //Pega o proximo token por meio do lexico
        return true;
    }
    error("Entrada inesperada: '%s'. Esperado: %s.", currentLexeme(), tagName(token_tag));
    return false;
}

/**
 * @brief Regra de derivacao inicial:
 *        program -> declarations begin statements end func_code
 *        Ordem do programa: variaveis globais e prototipos (TSG e TSF),
 *        escopo principal begin ... end, e por fim as implementacoes das
 *        funcoes. No Assembly, o escopo principal roda primeiro, chama a
 *        main e encerra o programa; o codigo das funcoes vem depois.
 * @return int true/false
 */
int program (void) {
    gen_preambule(); //Temporariamente cria um preambulo adicional que permite o uso das funcoes scanf e printf
    if ( !declarations() )
        return false;
    gen_preambule_code(); //Chamada do gerador de codigo para escrita do cabecalho da secao de codigo
    //Escopo principal, delimitado por begin ... end (sem cabecalho de funcao)
    if ( !match(BEGIN) )
        return false;
    if ( !statements() )
        return false;
    if ( !match(END) )
        return false;
    {
        type_symbol_table_func_entry *main_func = sym_func_find("main");
        if (main_func != NULL)
            gen_call(main_func->name, main_func->label, 0);
    }
    gen_epilog_code();
    //Codigo das funcoes, depois do escopo principal
    if ( !funcCode() )
        return false;
    //So da para saber se faltou alguma implementacao depois de ler o arquivo todo
    if ( !checkImplementedFunctions() )
        return false;
    gen_runtime(); //rotinas de apoio: conversao texto/numero na entrada e saida
    gen_data_section(); //Chamada do gerador de codigo para declaracao de variaveis
    return true;
}

/**
 * @brief Regra de derivacao para declaracoes
 * @return int true se todas as declaracoes estao corretas
 */
int declarations(void) {
    int errors_before = n_errors;
    while ( declaration() ); //Laco para processamento continuo das declaracoes
    return n_errors == errors_before;
}

/**
 * @brief Regra de derivacao declaracao:
 *        declaration -> type id ( declarationV | declarationF )
 *        O token apos o id diferencia as declaracao de variavel (';') da
 *        declaracao (prototipo) de funcao ('(').
 * @return int true se reconheceu uma declaracao; false no fim das declaracoes ou em erro
 */
int declaration (void) {
    char name[MAX_CHAR];
    int type;

    //Verifica o tipo da variavel/funcao
    type = lookahead->tag;
    if ( !isType(type) ) {
        //Qualquer outro token (begin, if, while, read, write, id, fim de arquivo, ...)
        //encerra as declaracoes; ele sera tratado pela regra seguinte
        return false;
    }
    match(type);
    if ( lookahead->tag != ID ) {
        error("Identificador esperado apos o tipo, encontrado '%s'.", currentLexeme());
        return false;
    }
    strcpy(name, lookahead->lexema);
    match(ID);

    if ( lookahead->tag == SEMICOLON )
        return declarationV(name, type);
    if ( lookahead->tag == OPEN_PAR )
        return declarationF(name, type);
    error("Era esperado ';' (declaracao de variavel) ou '(' (declaracao de funcao) apos '%s', encontrado '%s'.",
        name, currentLexeme());
    return false;
}

/**
 * @brief Regra de derivacao da declaracao de variavel: declarationV -> ';'
 *        A mesma regra serve para globais e locais; o que muda eh a tabela.
 *        Fora de funcao a variavel vai para a TSG e vira um rotulo na secao
 *        .data. Dentro de funcao vai para a TSL e ganha um espaco no frame.
 *        Um local pode ter o mesmo nome de uma global (shadowing), mas nao
 *        de outro local ou parametro da mesma funcao.
 *
 * @param name nome da variavel
 * @param type tipo da variavel
 * @return int true/false
 */
int declarationV(char *name, int type) {
    type_symbol_table_variables *target;

    if ( in_function ) {
        //Variavel local: recebe um deslocamento no frame da funcao (TSL)
        target = active_local;
        if (sym_find(name, target) != NULL) {
            error("Variavel local '%s' ja declarada nesta funcao.", name);
            return false;
        }
        if (sym_declare_local(name, type, target) == NULL) {
            n_errors++;
            return false;
        }
    } else {
        target = &global_symbol_table_variables;
        if (sym_find(name, target) != NULL) {
            error("Variavel '%s' ja declarada.", name);
            return false;
        }
        if (sym_func_find(name) != NULL) {
            error("'%s' ja foi declarado como funcao.", name);
            return false;
        }
        if (sym_declare(name, type, 0, target) == NULL) {
            n_errors++;
            return false;
        }
    }
    return match(SEMICOLON);
}

/**
 * @brief Regra de derivacao da declaracao (prototipo) de funcao:
 *        declarationF -> '(' param_list ')' ';'
 *        Insere a funcao na TSF (que gera o seu label) e registra os
 *        parametros como variaveis globais.
 *
 * @param name nome da funcao
 * @param type tipo da funcao
 * @return int true/false
 */
int declarationF(char *name, int type) {
    type_symbol_table_entry params[MAX_PARAMS];
    int n_params, i;

    if ( in_function ) {
        error("Funcao '%s' declarada dentro de outra funcao: os prototipos devem vir antes do 'begin' do escopo principal.", name);
        return false;
    }
    if ( sym_func_find(name) != NULL ) {
        error("Funcao '%s' ja declarada.", name);
        return false;
    }
    if ( sym_find(name, &global_symbol_table_variables) != NULL ) {
        error("'%s' ja foi declarado como variavel.", name);
        return false;
    }
    match(OPEN_PAR);
    if ( !paramList(params, &n_params) )
        return false;
    if ( !match(CLOSE_PAR) )
        return false;

    //Parametros serao TSL na implementacao; o prototipo apenas os conserva.
    for (i = 0; i < n_params; i++) {
        if (sym_func_find(params[i].name) != NULL || strcmp(params[i].name, name) == 0)
            error("Parametro '%s' da funcao '%s' tem o nome de uma funcao.", params[i].name, name);
    }
    if ( sym_func_declare(name, type, params, n_params) == NULL ) {
        n_errors++; //mensagem ja emitida por sym_func_declare
        return false;
    }
    return match(SEMICOLON);
}

/**
 * @brief Regra de derivacao da lista de parametros (prototipo e implementacao):
 *        param_list -> type id { ',' type id } | [vazio]
 *        Reconhece a lista e rejeita nomes repetidos; quem chama decide se
 *        registra ou compara.
 *
 * @param params vetor que recebe os parametros (tipo e nome)
 * @param n_params recebe a quantidade de parametros
 * @return int true/false
 */
int paramList(type_symbol_table_entry params[MAX_PARAMS], int *n_params) {
    int type, i;
    *n_params = 0;
    if ( lookahead->tag == CLOSE_PAR )
        return true; //[vazio]
    while (true) {
        type = lookahead->tag;
        if ( !isType(type) ) {
            error("Declaracao de parametro incorreta: esperado um tipo (int, float, char ou string), encontrado '%s'.", currentLexeme());
            return false;
        }
        match(type);
        if ( lookahead->tag != ID ) {
            error("Identificador do parametro esperado apos o tipo, encontrado '%s'.", currentLexeme());
            return false;
        }
        if ( *n_params >= MAX_PARAMS ) {
            error("Limite de %d parametros por funcao atingido.", MAX_PARAMS);
            return false;
        }
        for (i = 0; i < *n_params; i++) {
            if ( strcmp(params[i].name, lookahead->lexema) == 0 ) {
                error("Parametro '%s' declarado mais de uma vez na mesma lista de parametros.", lookahead->lexema);
                return false;
            }
        }
        params[*n_params].type = type;
        strcpy(params[*n_params].name, lookahead->lexema);
        params[*n_params].addr = 0;
        (*n_params)++;
        match(ID);
        if ( lookahead->tag != COMMA )
            return true;
        match(COMMA);
    }
}

/**
 * @brief Indica se o token eh um tipo de dado (int, float, char ou string)
 */
int isType(int tag) {
    return tag == INT || tag == FLOAT || tag == CHAR || tag == STRING;
}

/**
 * @brief Escreve o prototipo de uma funcao, ex.: "soma(int x, int y)", usado
 *        nas mensagens de erro
 *
 * @param func entrada da funcao na TSF
 * @param buffer recebe o prototipo
 * @param size tamanho do buffer
 */
void funcSignature(type_symbol_table_func_entry *func, char *buffer, int size) {
    int i, len;
    len = snprintf(buffer, size, "%s(", func->name);
    for (i = 0; i < func->n_params && len < size; i++)
        len += snprintf(buffer + len, size - len, "%s%s %s", i > 0 ? ", " : "",
            typeName(func->params[i].type), func->params[i].name);
    if (len < size)
        snprintf(buffer + len, size - len, ")");
}

/**
 * @brief Regra de derivacao para comandos. Ao final, stmt_returns indica se
 *        a sequencia garante um return: basta que algum comando dela garanta.
 * @return int true se os comandos terminaram sem erro (no fim de escopo ou de arquivo)
 */
int statements (void) {
    int errors_before = n_errors;
    int returns = false;
    while ( statement() )  //processa enquanto houver comandos
        returns = returns || stmt_returns;
    stmt_returns = returns;
    return n_errors == errors_before;
}

/**
 * @brief Regra de derivacao que processa os comandos. O primeiro token
 *        decide qual comando eh (read, write, if, while, return ou id),
 *        sem precisar voltar atras na entrada.
 *        Toda variavel eh buscada com sym_find_visible: primeiro na TSL da
 *        funcao atual, depois na TSG.
 *
 * @return int true se reconheceu um comando; false no fim de escopo ('}'),
 *         no fim de arquivo ou em erro
 */
int statement (void) {
    char lexeme_of_id[MAX_CHAR];
    type_symbol_table_entry *search_symbol;
    type_symbol_table_string_entry *gen_string;
    int type;
    char string_value[MAX_CHAR];

    stmt_returns = false; //so return e if/else com return nos dois ramos garantem retorno
    if (lookahead->tag == READ) {
        match(READ);
        strcpy(lexeme_of_id, lookahead->lexema);
        if ( !match(ID) )
            return false;
        search_symbol = sym_find_visible(lexeme_of_id, active_local);
        if (search_symbol == NULL) {
            error("Simbolo desconhecido (Variavel nao declarada): %s", lexeme_of_id);
            return false;
        }
        type = search_symbol->type;
        gen_read(search_symbol->asm_name, type);
        return match(SEMICOLON);
    } else if (lookahead->tag == WRITE) {
        match(WRITE);
        if ( lookahead->tag == STRING_CONST ) {
            strcpy(string_value, lookahead->lexema);
            //Reaproveita a constante caso ela ja esteja na tabela de simbolos
            gen_string = sym_string_find(string_value);
            if ( gen_string == NULL )
                gen_string = sym_string_declare(string_value);
            if ( gen_string == NULL ) {
                n_errors++; //mensagem ja emitida por sym_string_declare
                return false;
            }
            match(STRING_CONST);
            strcpy(lexeme_of_id, gen_string->name);
            gen_write(lexeme_of_id, STRING);
            return match(SEMICOLON);
        } else if ( lookahead->tag == ID) {
            char call_name[MAX_TOKSZ];
            strcpy(call_name, lookahead->lexema);
            match(ID);
            if (lookahead->tag == OPEN_PAR) {
                int kind;
                if (!callExpr(call_name, &kind))
                    return false;
                gen_write_expr(kind);
                return match(SEMICOLON);
            }
            strcpy(lexeme_of_id, call_name);
            search_symbol = sym_find_visible(call_name, active_local);
            if (search_symbol == NULL) {
                error("Simbolo desconhecido (Variavel nao declarada): %s", call_name);
                return false;
            }
            type = search_symbol->type;
            gen_write(search_symbol->asm_name, type);
            return match(SEMICOLON);
        } else {
            error("Comando write espera uma variavel ou uma constante string, encontrado '%s'.", currentLexeme());
            return false;
        }
    } else if (lookahead->tag == IF) {
        return ifStmt();
    } else if (lookahead->tag == WHILE) {
        return whileStmt();
    } else if (lookahead->tag == ID) {
        return idStmt();
    } else if ( (lookahead->tag == ENDTOKEN) || (lookahead->tag == END) ) {
        //Fim de arquivo ou fim de escopo ('}' / 'end'): nao ha mais comandos
        return false;
    } else if (lookahead->tag == RETURN) {
        return returnStmt();
    } else {
        error("Comando desconhecido: '%s'.", currentLexeme());
        return false;
    }
}

/**
 * @brief Regra de derivacao de um bloco de comandos: '{' statements '}'
 * (ou begin statements end)
 *
 * @return int true/false
 */
int block(void) {
    if ( !match(BEGIN) )
        return false;
    if ( !statements() )
        return false;
    return match(END);
}

/**
 * @brief Regra de derivacao do comando IF:
 *        if '(' B ')' block [ else block ]
 *        O if so garante um return se tiver else e os dois blocos garantirem.
 *
 *        Codigo gerado:
 *            <B>                ;deixa 0 ou 1 na pilha
 *            jz label_else      ;condicao falsa: pula o bloco do if
 *            <bloco do if>
 *            jmp label_end      ;(so com else)
 *          label_else:
 *            <bloco do else>
 *          label_end:
 *
 * @return int true se todas as derivacoes internas foram reconhecidas
 */
int ifStmt(void) {
    char label_else[MAX_CHAR];
    char label_end[MAX_CHAR];
    int then_returns;
    gen_label_name(label_else);
    gen_label_name(label_end);

    match(IF);
    if ( !match(OPEN_PAR) )
        return false;
    if ( !B() ) { //Expressao booleana
        error("Expressao booleana invalida no comando if.");
        return false;
    }
    gen_cond_jump(label_else);
    if ( !match(CLOSE_PAR) )
        return false;
    if ( !block() )
        return false;
    then_returns = stmt_returns;

    //Verifica se ocorre um ELSE
    if (lookahead->tag == ELSE) {
        gen_incond_jump(label_end);
        gen_label(label_else);
        match(ELSE);
        if ( !block() )
            return false;
        stmt_returns = then_returns && stmt_returns;
        gen_label(label_end);
    } else {
        stmt_returns = false; //sem else, o caminho com a condicao falsa nao retorna
        gen_label(label_else);
    }
    return true;
}

/**
 * @brief Regra de derivacao do comando WHILE:
 *        while '(' B ')' block
 *        O while nunca garante um return: o bloco pode nao ser executado.
 *
 *        Codigo gerado:
 *          label_begin:
 *            <B>
 *            jz label_end       ;condicao falsa: sai do laco
 *            <bloco>
 *            jmp label_begin    ;volta para testar de novo
 *          label_end:
 *
 * @return int true se todas as derivacoes internas foram reconhecidas
 */
int whileStmt(void) {
    char label_begin[MAX_CHAR];
    char label_end[MAX_CHAR];
    gen_label_name(label_begin);
    gen_label_name(label_end);

    match(WHILE);
    gen_label(label_begin); //o teste eh reavaliado a cada iteracao
    if ( !match(OPEN_PAR) )
        return false;
    if ( !B() ) { //Expressao booleana
        error("Expressao booleana invalida no comando while.");
        return false;
    }
    gen_cond_jump(label_end);
    if ( !match(CLOSE_PAR) )
        return false;
    if ( !block() )
        return false;
    gen_incond_jump(label_begin);
    gen_label(label_end);
    stmt_returns = false;
    return true;
}

/**
 * @brief Regra de derivacao dos comandos que comecam com id. Resolve a
 *        ambiguidade entre atribuicao e chamada de funcao pelo token seguinte:
 *        id_stmt -> id ( assign_stmt | call_stmt )
 *
 * @return int true/false
 */
int idStmt(void) {
    char id_name[MAX_CHAR];
    strcpy(id_name, lookahead->lexema);
    match(ID);
    if ( lookahead->tag == ASSIGN )
        return assignStmt(id_name);
    if ( lookahead->tag == OPEN_PAR )
        return callStmt(id_name);
    error("Esperado '=' (atribuicao) ou '(' (chamada de funcao) apos '%s', encontrado '%s'.", id_name, currentLexeme());
    return false;
}

/**
 * @brief Regra de derivacao da atribuicao: id '=' valor ';'
 *        O valor deve corresponder ao tipo da variavel:
 *          int    -> expressao inteira (int/char)
 *          float  -> expressao inteira ou float (inteiro eh convertido)
 *          char   -> expressao inteira (constante char, variavel char, ...)
 *          string -> constante string ou outra variavel string
 * 
 * @param var_name nome da variavel (o id ja foi consumido)
 * @return int true/false
 */
int assignStmt(char *var_name) {
    type_symbol_table_entry *var;
    int kind;

    var = sym_find_visible(var_name, active_local);
    if ( var == NULL ) {
        if ( sym_func_find(var_name) != NULL )
            error("'%s' eh uma funcao e nao pode receber valor.", var_name);
        else
            error("Variavel '%s' nao declarada.", var_name);
        return false;
    }
    if ( !match(ASSIGN) )
        return false;

    if ( var->type == STRING ) {
        if ( !stringValue(var_name) )
            return false;
        return match(SEMICOLON);
    }

    if ( lookahead->tag == STRING_CONST ) {
        error("Tipo incompativel: variavel '%s' (%s) nao pode receber a constante string %s.",
            var_name, typeName(var->type), lookahead->lexema);
        return false;
    }
    kind = E();
    if ( !kind )
        return false;
    if ( kind == EXPR_BOOL ) {
        error("Tipo incompativel: variavel '%s' (%s) deve receber uma expressao aritmetica, nao uma comparacao.",
            var_name, typeName(var->type));
        return false;
    }
    switch (var->type) {
        case INT:
        case CHAR:
            if ( kind == EXPR_FLOAT ) {
                error("Tipo incompativel: variavel '%s' (%s) nao pode receber uma expressao float (perda da parte fracionaria).",
                    var_name, typeName(var->type));
                return false;
            }
            break;
        case FLOAT:
            if ( kind == EXPR_INT )
                genIntToFloat(0);
            break;
    }
    gen_assign(var->asm_name, var->type);
    return match(SEMICOLON);
}

/**
 * @brief Regra de derivacao da chamada de funcao (procedimento):
 *        call_stmt -> '(' [ arg { ',' arg } ] ')' ';'
 *        arg       -> id | E | string_const
 *        Verifica se a funcao esta na TSF, se a quantidade de argumentos eh a
 *        do prototipo e se cada argumento eh adequado ao parametro (ver
 *        argument). Os argumentos sao empilhados, da esquerda para a direita,
 *        e formam os parametros do frame da funcao chamada; a funcao eh
 *        chamada com jal e o valor de retorno eh descartado.
 *
 * @param func_name nome da funcao (o id ja foi consumido)
 * @return int true/false
 */
int callStmt(char *func_name) {
    type_symbol_table_func_entry *func;
    char signature[MAX_CHAR];
    int n_args;

    func = sym_func_find(func_name);
    if ( func == NULL ) {
        if ( sym_find(func_name, &global_symbol_table_variables) != NULL )
            error("'%s' eh uma variavel, nao uma funcao.", func_name);
        else
            error("Funcao '%s' nao declarada (sem prototipo).", func_name);
        return false;
    }
    funcSignature(func, signature, sizeof(signature));
    match(OPEN_PAR);

    n_args = 0;
    if ( lookahead->tag != CLOSE_PAR ) {
        while (true) {
            if ( n_args < func->n_params ) {
                if ( !argument(func, n_args) )
                    return false;
            } else { //argumento excedente: apenas reconhecido, para contar a quantidade
                if ( lookahead->tag == STRING_CONST )
                    match(STRING_CONST);
                else if ( !E() )
                    return false;
            }
            n_args++;
            if ( lookahead->tag != COMMA )
                break;
            match(COMMA);
        }
    }
    if ( !match(CLOSE_PAR) )
        return false;
    if ( n_args != func->n_params ) {
        error("Quantidade de parametros incorreta na chamada de '%s': informado(s) %d, esperado(s) %d. Prototipo: %s.",
            func_name, n_args, func->n_params, signature);
        return false;
    }
    //Os argumentos ja estao empilhados (o ultimo no topo)
    gen_call(func->name, func->label, n_args);
    func->called = true;
    return match(SEMICOLON);
}

/**
 * @brief Regra de derivacao da chamada funcional, usada como operando de uma
 *        expressao: call_expr -> id '(' [ arg { ',' arg } ] ')'
 *        Os argumentos sao empilhados como em callStmt; depois da chamada o
 *        valor de retorno (rax) eh empilhado. Chamadas aninhadas, como
 *        f(g(x)), funcionam porque o resultado de g fica na pilha como
 *        argumento de f.
 *
 * @param func_name nome da funcao (o id ja foi consumido)
 * @param kind recebe o tipo do valor de retorno (EXPR_INT ou EXPR_FLOAT)
 * @return int true/false
 */
int callExpr(char *func_name, int *kind) {
    type_symbol_table_func_entry *func = sym_func_find(func_name);
    char signature[MAX_CHAR];
    int n_args = 0;

    if (func == NULL) {
        error("Funcao '%s' nao declarada.", func_name);
        return false;
    }
    if (!match(OPEN_PAR))
        return false;
    funcSignature(func, signature, sizeof(signature));
    if (lookahead->tag != CLOSE_PAR) {
        while (true) {
            if (n_args >= func->n_params) {
                if (!E())
                    return false;
            } else if (!argument(func, n_args)) {
                return false;
            }
            n_args++;
            if (lookahead->tag != COMMA)
                break;
            match(COMMA);
        }
    }
    if (!match(CLOSE_PAR))
        return false;
    if (n_args != func->n_params) {
        error("Quantidade de parametros incorreta na chamada de '%s': informado(s) %d, esperado(s) %d. Prototipo: %s.",
            func_name, n_args, func->n_params, signature);
        return false;
    }
    gen_call_value(func_name, func->label, n_args);
    *kind = func->type == FLOAT ? EXPR_FLOAT : EXPR_INT;
    func->called = true;
    return true;
}

/**
 * @brief Reconhece um argumento da chamada, verifica se ele eh adequado ao
 *        parametro correspondente do prototipo e o empilha (cada argumento
 *        ocupa 8 bytes na pilha):
 *          - expressao (E, incluindo id e chamada funcional): o tipo deve ser
 *            compativel com o do parametro, como na atribuicao (int -> float
 *            eh convertido); o valor eh empilhado;
 *          - constante string ou variavel string: so para parametro string;
 *            eh empilhado o endereco da string, que a funcao chamada copia
 *            para o seu frame (ver gen_copy_string_param).
 *
 * @param func funcao chamada (entrada da TSF)
 * @param index posicao do argumento (0 = primeiro)
 * @return int true/false
 */
int argument(type_symbol_table_func_entry *func, int index) {
    type_symbol_table_entry *param, *var;
    type_symbol_table_string_entry *str;
    char signature[MAX_CHAR];
    int kind;

    param = &(func->params[index]);
    funcSignature(func, signature, sizeof(signature));

    if ( lookahead->tag == STRING_CONST ) {
        if ( param->type != STRING ) {
            error("Parametro %d da chamada de '%s' deve ser %s, encontrada a constante string %s. Prototipo: %s.",
                index + 1, func->name, typeName(param->type), lookahead->lexema, signature);
            return false;
        }
        str = sym_string_find(lookahead->lexema);
        if ( str == NULL )
            str = sym_string_declare(lookahead->lexema);
        if ( str == NULL ) {
            n_errors++; //mensagem ja emitida por sym_string_declare
            return false;
        }
        gen_push_address(str->name);
        return match(STRING_CONST);
    }

    //Variavel string: empilha o seu endereco. Qualquer outro argumento que
    //comece com id (variavel, chamada funcional ou expressao como n - 1) eh
    //tratado como expressao aritmetica.
    var = (lookahead->tag == ID) ? sym_find_visible(lookahead->lexema, active_local) : NULL;
    if ( var != NULL && var->type == STRING ) {
        if ( param->type != STRING ) {
            error("Parametro %d da chamada de '%s' (%s) nao pode receber uma variavel string. Prototipo: %s.",
                index + 1, func->name, typeName(param->type), signature);
            return false;
        }
        gen_push_address(var->asm_name);
        return match(ID);
    }

    kind = E();
    if ( !kind )
        return false;

    if ( param->type == STRING ) {
        error("Parametro %d da chamada de '%s' (string) deve receber uma constante string ou uma variavel string. Prototipo: %s.",
            index + 1, func->name, signature);
        return false;
    }
    if ( kind == EXPR_BOOL ) {
        error("Parametro %d da chamada de '%s' deve receber uma expressao aritmetica, nao uma comparacao. Prototipo: %s.",
            index + 1, func->name, signature);
        return false;
    }
    if ( kind == EXPR_FLOAT && (param->type == INT || param->type == CHAR) ) {
        error("Parametro %d da chamada de '%s' (%s) nao pode receber uma expressao float. Prototipo: %s.",
            index + 1, func->name, typeName(param->type), signature);
        return false;
    }
    if ( kind == EXPR_INT && param->type == FLOAT )
        genIntToFloat(0);
    return true;
}

/**
 * @brief Regra de derivacao do codigo das funcoes, apos o escopo principal:
 *        func_code -> func_impl func_code | [vazio]
 *
 * @return int true se todas as funcoes foram reconhecidas e o arquivo terminou
 */
int funcCode(void) {
    while ( isType(lookahead->tag) ) {
        if ( !funcImpl() )
            return false;
    }
    if ( lookahead->tag == ENDTOKEN )
        return true;
    if ( lookahead->tag == END )
        error("Fim de escopo '%s' sem inicio de escopo correspondente.", currentLexeme());
    else
        error("Apos o 'end' do escopo principal so pode haver a implementacao de funcoes, encontrado '%s'.", currentLexeme());
    return false;
}

/**
 * @brief Regra de derivacao da implementacao de uma funcao:
 *        func_impl -> type id '(' param_list ')' begin declarations statements end
 *        So funcoes prototipadas (na TSF) podem ser implementadas, uma unica
 *        vez, com o mesmo tipo e os mesmos parametros do prototipo. Ao entrar
 *        na funcao eh criada a sua TSL (parametros e variaveis locais, cada um
 *        com o seu deslocamento em relacao a rbp), removida ao sair. No codigo
 *        gerado, cada chamada cria um novo frame com esse formato.
 *
 * @return int true/false
 */
int funcImpl(void) {
    type_symbol_table_func_entry *func;
    type_symbol_table_entry params[MAX_PARAMS];
    char name[MAX_CHAR];
    char signature[MAX_CHAR];
    char string_slot[MAX_PARAMS][MAX_TOKSZ]; //enderecos empilhados dos argumentos string
    type_symbol_table_entry *string_param[MAX_PARAMS];
    int type, n_params, i, n_string_params, body_returns;

    type = lookahead->tag;
    match(type);
    if ( lookahead->tag != ID ) {
        error("Identificador da funcao esperado apos o tipo, encontrado '%s'.", currentLexeme());
        return false;
    }
    strcpy(name, lookahead->lexema);
    func = sym_func_find(name);
    if ( func == NULL ) {
        error("Funcao '%s' nao prototipada: so podem ser implementadas funcoes declaradas antes do 'begin'.", name);
        return false;
    }
    funcSignature(func, signature, sizeof(signature));
    if ( func->implemented ) {
        error("Funcao '%s' ja implementada.", name);
        return false;
    }
    if ( type != func->type ) {
        error("Funcao '%s' implementada com tipo %s, mas prototipada com tipo %s.", name, typeName(type), typeName(func->type));
        return false;
    }
    match(ID);
    if ( !match(OPEN_PAR) )
        return false;
    if ( !paramList(params, &n_params) )
        return false;
    if ( !match(CLOSE_PAR) )
        return false;
    if ( n_params != func->n_params ) {
        error("Funcao '%s' implementada com %d parametro(s), mas o prototipo tem %d: %s.", name, n_params, func->n_params, signature);
        return false;
    }
    for (i = 0; i < n_params; i++) {
        if ( params[i].type != func->params[i].type || strcmp(params[i].name, func->params[i].name) != 0 ) {
            error("Parametro %d da implementacao de '%s' (%s %s) difere do prototipo: %s.",
                i + 1, name, typeName(params[i].type), params[i].name, signature);
            return false;
        }
    }
    //Daqui em diante o cabecalho bate com o prototipo. Passos:
    // 1. cria a TSL da funcao (entrada no escopo local);
    // 2. coloca os parametros na TSL, com o deslocamento de cada um;
    // 3. gera o label e o preambulo (push rbp / mov rbp, rsp);
    // 4. le as declaracoes locais e reserva o espaco delas (sub rsp);
    // 5. compila os comandos do corpo;
    // 6. gera o epilogo e remove a TSL (saida do escopo local);
    // 7. confere se todos os caminhos executam um return.
    func->implemented = true;
    active_local = sym_local_push(func);
    active_func = func;
    if (active_local == NULL)
        return false;
    //Parametros na TSL: o argumento i foi empilhado pelo chamador e fica em
    //[rbp+16+8*(n-1-i)]. Um parametro string recebe um buffer local, para onde
    //a string apontada pelo argumento eh copiada no inicio da funcao.
    n_string_params = 0;
    for (i = 0; i < n_params; i++) {
        int offset = 2 * FRAME_SLOT + FRAME_SLOT * (n_params - 1 - i);
        if (params[i].type == STRING) {
            snprintf(string_slot[n_string_params], MAX_TOKSZ, "rbp+%d", offset);
            string_param[n_string_params] = sym_declare_local(params[i].name, STRING, active_local);
            n_string_params++;
        } else {
            sym_declare_param(params[i].name, params[i].type, offset, active_local);
        }
    }
    snprintf(active_function_end_label, sizeof(active_function_end_label), "%s__end", func->label);
    gen_func_begin(func->name, func->label);
    in_function = true;
    active_function_has_return = false;
    if ( !match(BEGIN) )
        return false;
    if ( !declarations() )
        return false;
    //Todos os locais ja estao na TSL: reserva o espaco deles no frame
    gen_func_frame(active_local->frame_size);
    for (i = 0; i < n_string_params; i++)
        gen_copy_string_param(string_slot[i], string_param[i]->asm_name);
    if ( !statements() )
        return false;
    body_returns = stmt_returns;
    if ( !match(END) )
        return false;
    in_function = false;
    //Todo return desvia para este label, onde fica o unico epilogo da funcao
    gen_label(active_function_end_label);
    gen_func_end(func->name);
    if (print_tables)
        printSTLocal(func, active_local); //a TSL eh removida logo a seguir
    //Fim do escopo local: os nomes da funcao deixam de ser visiveis. A TSL
    //so existe durante a compilacao; em execucao quem guarda os valores eh o
    //frame, criado de novo a cada chamada.
    sym_local_pop(func);
    active_local = NULL;
    active_func = NULL;
    in_function = false;
    if (!active_function_has_return)
        error("Funcao '%s' nao possui comando 'return'.", name);
    else if (!body_returns)
        error("Funcao '%s' pode terminar sem executar 'return': nem todos os caminhos retornam valor (if sem else ou while nao garantem retorno).", name);
    return true;
}

/**
 * @brief Verifica, ao final da compilacao, se toda funcao declarada
 *        (prototipo) foi implementada, tenha sido chamada ou nao. A funcao
 *        main eh verificada a parte, em checkMainFunction.
 *
 * @return int true/false
 */
int checkImplementedFunctions(void) {
    int i, ok = true;
    type_symbol_table_func_entry *func;
    for (i = 0; i < symbol_table_func.n_funcs; i++) {
        func = &(symbol_table_func.func[i]);
        if ( func->implemented || strcmp(func->name, "main") == 0 )
            continue;
        if ( func->called )
            error("Funcao '%s' chamada mas nao implementada.", func->name);
        else
            error("Funcao '%s' declarada (prototipo) mas nao implementada.", func->name);
        ok = false;
    }
    return ok;
}

/**
 * @brief Processa o valor atribuido a uma variavel string: uma constante
 *        string ou outra variavel string
 * 
 * @param var_name nome da variavel string de destino
 * @return int true/false
 */
int stringValue(char *var_name) {
    type_symbol_table_string_entry *str;
    type_symbol_table_entry *dest;
    type_symbol_table_entry *source;

    dest = sym_find_visible(var_name, active_local);
    if (dest == NULL) {
        error("Variavel '%s' nao declarada.", var_name);
        return false;
    }

    if ( lookahead->tag == STRING_CONST ) {
        str = sym_string_find(lookahead->lexema);
        if ( str == NULL )
            str = sym_string_declare(lookahead->lexema);
        if ( str == NULL ) {
            n_errors++; //mensagem ja emitida por sym_string_declare
            return false;
        }
        gen_assign_string(dest->asm_name, str->name);
        return match(STRING_CONST);
    }
    if ( lookahead->tag == ID ) {
        source = sym_find_visible(lookahead->lexema, active_local);
        if ( source == NULL ) {
            error("Variavel '%s' nao declarada.", lookahead->lexema);
            return false;
        }
        if ( source->type != STRING ) {
            error("Tipo incompativel: variavel '%s' (string) nao pode receber a variavel '%s' (%s).",
                var_name, source->name, typeName(source->type));
            return false;
        }
        gen_assign_string(dest->asm_name, source->asm_name);
        return match(ID);
    }
    error("Tipo incompativel: variavel '%s' (string) deve receber uma constante string ou uma variavel string, encontrado '%s'.",
        var_name, currentLexeme());
    return false;
}

/**
 * @brief Devolve o nome de um tipo de variavel, usado nas mensagens de erro
 */
const char *typeName(int type) {
    switch (type) {
        case INT:    return "int";
        case FLOAT:  return "float";
        case CHAR:   return "char";
        case STRING: return "string";
        default:     return "desconhecido";
    }
}

/**
 * @brief Indica se o tipo de expressao eh numerico (int ou float)
 */
int isNumeric(int kind) {
    return kind == EXPR_INT || kind == EXPR_FLOAT;
}

/**
 * @brief Iguala os tipos dos dois operandos do topo da pilha antes de uma
 *        operacao: se um for int e o outro float, o int eh convertido.
 * 
 * @param left tipo do operando da esquerda (abaixo do topo)
 * @param right tipo do operando da direita (topo da pilha)
 * @return int tipo resultante (EXPR_INT ou EXPR_FLOAT)
 */
int promote(int left, int right) {
    if ( left == right )
        return left;
    if ( left == EXPR_INT )
        genIntToFloat(1); //converte o operando da esquerda
    else
        genIntToFloat(0); //converte o operando da direita
    return EXPR_FLOAT;
}

/**
 * @brief Regra de derivação que analisa expressoes booleanas, no padrao
 *        '[id | exp_aritmetica] op_rel [id | expressoes aritmetica]', combinadas
 *        pelos operadores logicos '&&' e '||'
 *
 * @return int true se a expressao eh booleana e bem formada; false caso contrario
 */
int B() {
    int kind;
    kind = BOr();
    if ( !kind )
        return false; //erro especifico ja emitido
    if ( kind != EXPR_BOOL ) {
        error("Expressao booleana esperada: use um operador relacional (<, >, <=, >=, ==, !=), por exemplo 'x > 0'.");
        return false;
    }
    return true;
}

/**
 * @brief BOr -> BAnd BOrR
 * @return int tipo da expressao (EXPR_INT / EXPR_FLOAT / EXPR_BOOL) ou false em erro
 */
int BOr() {
    int kind;
    kind = BAnd();
    if ( !kind )
        return false;
    return BOrR(kind);
}

/**
 * @brief BOrR -> '||' BAnd BOrR | [vazio]
 * @param left tipo do operando a esquerda
 * @return int tipo da expressao ou false em erro
 */
int BOrR(int left) {
    if (lookahead->tag == OR) {
        int right;
        char label_end[MAX_CHAR];
        match(OR);
        if ( left != EXPR_BOOL ) {
            error("O operador '||' exige operandos booleanos (comparacoes).");
            return false;
        }
        gen_logic_begin(OR, label_end); //curto-circuito: pula a direita se a esquerda for verdadeira
        right = BAnd();
        if ( !right )
            return false;
        if ( right != EXPR_BOOL ) {
            error("O operador '||' exige operandos booleanos (comparacoes).");
            return false;
        }
        gen_label(label_end);
        return BOrR(EXPR_BOOL);
    }
    return left;
}

/**
 * @brief BAnd -> BRel BAndR
 * @return int tipo da expressao ou false em erro
 */
int BAnd() {
    int kind;
    kind = BRel();
    if ( !kind )
        return false;
    return BAndR(kind);
}

/**
 * @brief BAndR -> '&&' BRel BAndR | [vazio]
 * @param left tipo do operando a esquerda
 * @return int tipo da expressao ou false em erro
 */
int BAndR(int left) {
    if (lookahead->tag == AND) {
        int right;
        char label_end[MAX_CHAR];
        match(AND);
        if ( left != EXPR_BOOL ) {
            error("O operador '&&' exige operandos booleanos (comparacoes).");
            return false;
        }
        gen_logic_begin(AND, label_end); //curto-circuito: pula a direita se a esquerda for falsa
        right = BRel();
        if ( !right )
            return false;
        if ( right != EXPR_BOOL ) {
            error("O operador '&&' exige operandos booleanos (comparacoes).");
            return false;
        }
        gen_label(label_end);
        return BAndR(EXPR_BOOL);
    }
    return left;
}

/**
 * @brief BRel -> E [ rel_operator E ]
 *        Cada lado pode ser um id, um numero ou uma expressao aritmetica
 *        (int ou float; se os tipos forem diferentes, o int eh convertido).
 * @return int tipo da expressao ou false em erro
 */
int BRel() {
    int left, right, operator;
    char operator_lexeme[MAX_CHAR];

    left = E();
    if ( !left )
        return false;
    if ( !isRelOperator(lookahead->tag) )
        return left; //sem operador relacional: o tipo eh o da expressao

    strcpy(operator_lexeme, lookahead->lexema);
    boolOperator(&operator);
    right = E();
    if ( !right )
        return false;
    if ( !isNumeric(left) || !isNumeric(right) ) {
        error("O operador '%s' exige operandos aritmeticos (id ou expressao aritmetica).", operator_lexeme);
        return false;
    }
    gen_bool(operator, promote(left, right));
    return EXPR_BOOL;
}

int isRelOperator(int tag) {
    return tag == EQUAL || tag == NE || tag == LT || tag == GT || tag == LE || tag == GE;
}

int boolOperator(int *operator) {
    int lookahead_tag;
    lookahead_tag = lookahead->tag;
    *operator = -1;

    if ( isRelOperator(lookahead_tag) ) {
        *operator = lookahead_tag;
        match(lookahead_tag);
        return true;
    } else {
        error("Operador relacional esperado, encontrado '%s'.", currentLexeme());
        return false;
    }
}

//------
/* Funções que representam a gramatica que reconhece expressoes aritmeticas */
/* Elaborada nas primeiras aulas. Retornam o tipo da expressao reconhecida  */
/* (EXPR_INT, EXPR_FLOAT ou EXPR_BOOL, este ultimo apenas entre           */
/* parenteses), ou false em caso de erro.                                   */
/*                                                                          */
/* A regra natural E -> E + T tem recursao a esquerda, que faria E()       */
/* chamar E() sem consumir nada. Por isso ela foi reescrita como           */
/* E -> T ER e ER -> + T ER | vazio (o mesmo para T e TR). A precedencia   */
/* sai da propria gramatica: '*' e '/' ficam em T, mais perto de F, e por  */
/* isso sao resolvidos antes de '+' e '-'.                                  */
/*                                                                          */
/* O codigo gerado eh de maquina de pilha: cada operando eh empilhado e    */
/* cada operador desempilha dois valores e empilha o resultado, na ordem   */
/* da notacao pos-fixa. Ex.: a + b * 2  ->  push a, push b, push 2, mult,  */
/* add.                                                                     */
int E() {
    int kind;
    kind = T();
    if ( !kind )
        return false;
    return ER(kind);
}

int ER(int left) {
    if (lookahead->tag == '+' || lookahead->tag == '-') {
        int right, operator, kind;
        operator = lookahead->tag;
        match(operator);
        right = T();
        if ( !right )
            return false;
        if ( !isNumeric(left) || !isNumeric(right) ) {
            error("O operador '%c' exige operandos aritmeticos.", operator);
            return false;
        }
        kind = promote(left, right);
        if (operator == '+')
            genAdd(kind);
        else
            genSub(kind);
        return ER(kind);
    }
    return left; //[vazio]: o proximo token eh verificado por quem chamou
}

int T() {
    int kind;
    kind = F();
    if ( !kind )
        return false;
    return TR(kind);
}

int TR(int left) {
    if (lookahead->tag == '*' || lookahead->tag == '/') {
        int right, operator, kind;
        operator = lookahead->tag;
        match(operator);
        right = F();
        if ( !right )
            return false;
        if ( !isNumeric(left) || !isNumeric(right) ) {
            error("O operador '%c' exige operandos aritmeticos.", operator);
            return false;
        }
        kind = promote(left, right);
        if (operator == '*')
            genMult(kind);
        else
            genDiv(kind);
        return TR(kind);
    }
    return left; //[vazio]
}

int F() {
    if (lookahead->tag == '(') {
        int kind;
        match('(');
        kind = BOr(); //permite agrupar tanto expressoes aritmeticas quanto booleanas
        if ( !kind )
            return false;
        if ( !match(')') )
            return false;
        return kind;
    } else if (lookahead->tag == '-') { //menos unario
        int kind;
        match('-');
        kind = F();
        if ( !kind )
            return false;
        if ( !isNumeric(kind) ) {
            error("O menos unario exige um operando aritmetico.");
            return false;
        }
        genNeg(kind);
        return kind;
    } else if (lookahead->tag == NUM) {
        char lexema[MAX_TOKEN];
        strcpy(lexema, lookahead->lexema);
        match(NUM);
        if ( strchr(lexema, '.') != NULL ) {
            genFloatNum(lexema);
            return EXPR_FLOAT;
        }
        genNum(lexema);
        return EXPR_INT;
    } else if (lookahead->tag == CHAR_CONST) { //char eh tratado como inteiro (codigo ASCII)
        char value[MAX_TOKEN];
        sprintf(value, "%d", lookahead->value);
        match(CHAR_CONST);
        genNum(value);
        return EXPR_INT;
    } else if (lookahead->tag == ID) {
        char lexema[MAX_TOKEN];
        type_symbol_table_entry *search_symbol;
        strcpy(lexema, lookahead->lexema);
        match(ID);
        if (lookahead->tag == OPEN_PAR) {
            int kind;
            if (!callExpr(lexema, &kind))
                return false;
            return kind;
        }
        search_symbol = sym_find_visible(lexema, active_local);
        if (search_symbol == NULL) {
            if (sym_func_find(lexema) != NULL)
                error("'%s' eh uma funcao: para usar o seu valor, chame-a com parenteses, como %s(...).", lexema, lexema);
            else
                error("Variavel '%s' nao declarada.", lexema);
            return false;
        }
        if (search_symbol->type == STRING) {
            error("Variavel '%s' eh do tipo string e nao pode ser usada em expressoes.", lexema);
            return false;
        }
        gen_push_var(search_symbol->asm_name, search_symbol->type); //empilha o conteudo da variavel
        return search_symbol->type == FLOAT ? EXPR_FLOAT : EXPR_INT;
    } else {
        error("Operando esperado (id, numero, constante char ou '('), encontrado '%s'.", currentLexeme());
        return false;
    }
}
/*fim da importação */
//------


//--------------------- MAIN -----------------------

/**
 * @brief Funcao principal (main) do compilador
 *
 * @return int EXIT_SUCCESS ou EXIT_FAILURE
 */
int main(int argc, char *argv[]) {
    int ok;
    char *input_name;

    //Inicializa as tabelas de simbolos (variaveis, strings e funcoes)
    initSymbolTableVariables(&global_symbol_table_variables);
    initSymbolTableString();
    initSymbolTableFunc();

    //Verifica a passagem de parametro: [-ts] arquivo
    if (argc == 3 && strcmp(argv[1], "-ts") == 0) {
        print_tables = true; //imprime as tabelas de simbolos (DEBUG)
        input_name = argv[2];
    } else if (argc == 2) {
        input_name = argv[1];
    } else {
        printf("[ERRO]\n\tÉ necessário informar um arquivo de entrada (código) como parâmetro.\n");
        printf("\tUso: %s [-ts] <arquivo>   (-ts imprime as tabelas de simbolos)\n\n", argv[0]);
        exit(EXIT_FAILURE);
    }

    initLex(input_name); //Carrega codigo
    lookahead = getToken(); //Inicializacao do lookahead

    //Abre o arquivo de saida
    snprintf(output_file_name, sizeof(output_file_name), "%s.asm", input_name);
    output_file = fopen(output_file_name, "w+");
    if (output_file == NULL) {
        printf("[ERRO]\n\tNao foi possivel criar o arquivo de saida: %s\n\n", output_file_name);
        exit(EXIT_FAILURE);
    }

    ok = program();
    if (ok)
        ok = checkMainFunction();

    if (print_tables) {
        printSTVariables(&global_symbol_table_variables);
        printSTString();
        printSTFunc();
    }
    fclose(output_file);
    free(lookahead);
    if ( !ok || n_errors > 0 ) {
        remove(output_file_name); //nao deixa um .asm incompleto
        printf("FALHA NA COMPILACAO DO PROGRAMA (%d erro(s))\n", n_errors);
        return EXIT_FAILURE;
    }
    printf("Compilacao concluida: %s\n", output_file_name);
    return EXIT_SUCCESS;
}

/**
 * @brief Regra de derivacao do comando RETURN:
 *        return E ';'
 *        O tipo da expressao deve ser compativel com o tipo da funcao.
 *        O valor calculado fica no topo da pilha; ele vai para rax (o $v0
 *        do MIPS) e o codigo salta para o epilogo da funcao, que desfaz o
 *        frame e volta ao chamador.
 *
 * @return int true se todas as derivacoes internas foram reconhecidas
 */
int returnStmt(void) {
    int kind;

    if (!in_function || active_func == NULL) {
        error("Comando 'return' somente pode ser usado dentro de uma funcao.");
        return false;
    }
    match(RETURN);
    kind = E();
    if (!kind)
        return false;
    if (kind == EXPR_BOOL) {
        error("Tipo incompativel no return da funcao '%s': nao pode ser comparacao booleana.", active_func->name);
        return false;
    }
    if (kind == EXPR_FLOAT && (active_func->type == INT || active_func->type == CHAR)) {
        error("Tipo incompativel no return da funcao '%s': %s nao pode receber float.", active_func->name, typeName(active_func->type));
        return false;
    }
    if (kind == EXPR_INT && active_func->type == FLOAT)
        genIntToFloat(0);
    if (active_func->type == STRING) {
        error("Tipo incompativel no return da funcao '%s': string exige constante ou variavel string.", active_func->name);
        return false;
    }
    gen_return_value();
    gen_return_jump(active_function_end_label);
    active_function_has_return = true;
    stmt_returns = true;
    return match(SEMICOLON);
}

/**
 * @brief Verifica a funcao main obrigatoria: declarada, sem parametros, do
 *        tipo int e implementada. Eh chamada depois de program(), quando o
 *        arquivo inteiro ja foi lido.
 *
 * @return int true/false
 */
int checkMainFunction(void) {
    type_symbol_table_func_entry *main_func = sym_func_find("main");
    if (main_func == NULL) {
        error("Funcao obrigatoria 'main' nao declarada.");
        return false;
    }
    if (main_func->n_params != 0) {
        error("Funcao 'main' deve ser declarada sem parametros.");
        return false;
    }
    if (main_func->type != INT) {
        error("Funcao 'main' deve ter tipo int.");
        return false;
    }
    if (!main_func->implemented) {
        error("Funcao obrigatoria 'main' nao implementada.");
        return false;
    }
    return true;
}
