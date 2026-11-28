int soma(int a, int b);
int metade(int v);
int conta(int limite);
int saudacao(string quem);
int main();

begin
end

int soma(int a, int b) begin
    int r;
    r = a + b;
    return r;
end

int metade(int v) begin
    int r;
    r = v / 2;
    return r;
end

int conta(int limite) begin
    int i;
    int r;
    i = 1;
    r = 0;
    while (i <= limite) {
        r = r + i;
        i = i + 1;
    }
    return r;
end

int saudacao(string quem) begin
    write "ola,";
    write quem;
    return 0;
end

int main() begin
    int total;
    int resultado;
    total = soma(2, 3);
    write total;
    resultado = metade(10);
    write resultado;
    resultado = conta(3);
    write resultado;
    saudacao("UFMT");
    return 0;
end
