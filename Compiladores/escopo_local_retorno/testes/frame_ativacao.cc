int g;
string gs;
float media(float a, int b);
int soma3(int a, int b, int c);
int eco(string s, int n);
int letras(char c, string s, int k);
int fib(int n);
int main();

begin
    g = 100;
    gs = "global";
end

float media(float a, int b) begin
    float r;
    r = (a + b) / 2;
    return r;
end

int soma3(int a, int b, int c) begin
    return a * 100 + b * 10 + c;
end

int eco(string s, int n) begin
    string local;
    local = s;
    s = "alterado";
    write local;
    write s;
    if (n > 0) {
        eco("rec", n - 1);
    }
    write local;
    return n;
end

int letras(char c, string s, int k) begin
    char d;
    d = c + k;
    write d;
    write s;
    return d;
end

int fib(int n) begin
    if (n < 2) {
        return n;
    } else {
        return fib(n - 1) + fib(n - 2);
    }
end

int main() begin
    int x;
    float f;
    string nome;
    char c;
    read x;
    read f;
    read nome;
    read c;
    write media(f, x);
    write soma3(1, soma3(0, 2, 3), fib(6));
    write soma3(fib(1), fib(2) + fib(3), soma3(0, 0, 4));
    eco(nome, 1);
    write nome;
    write gs;
    eco(gs, 0);
    write letras(c, "abc", 2);
    x = 0;
    while (x < 3) {
        if (x == 1) { write "um"; } else { write x; }
        x = x + 1;
    }
    write g;
    return 0;
end
