int fatorial(int n);
int main();

begin
end

int fatorial(int n) begin
    int r;
    int n1;
    r = 1;
    if (n > 1) {
        n1 = n - 1;
        r = n * fatorial(n1);
    }
    return r;
end

int main() begin
    int r;
    r = fatorial(5);
    write r;
    return 0;
end
