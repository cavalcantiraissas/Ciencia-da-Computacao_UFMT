int dobra(int n);
int main();

begin
end

int dobra(int n) begin
    int resultado;
    resultado = n * 2;
    return resultado;
end

int main() begin
    int x;
    x = dobra(21);
    write dobra(21);
    write x;
    return 0;
end
