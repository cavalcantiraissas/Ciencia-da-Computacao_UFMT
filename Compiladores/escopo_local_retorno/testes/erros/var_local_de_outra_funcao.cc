int dobro(int n);
int main();

begin
end

int dobro(int n) begin
    int resultado;
    resultado = n * 2;
    return resultado;
end

int main() begin
    write dobro(4);
    write resultado;
    return 0;
end
