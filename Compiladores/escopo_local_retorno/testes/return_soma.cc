int soma(int a, int b);
int main();

begin
end

int soma(int a, int b) begin
    int r;
    r = a + b;
    return r;
end

int main() begin
    int x;
    x = soma(10, 20);
    write x;
    return 0;
end
