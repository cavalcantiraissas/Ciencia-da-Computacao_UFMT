int fib(int n);
int main();

begin
end

int fib(int n) begin
    if (n < 2) {
        return n;
    } else {
        return fib(n - 1) + fib(n - 2);
    }
end

int main() begin
    int i;
    i = 0;
    while (i <= 10) {
        write fib(i);
        i = i + 1;
    }
    return 0;
end
