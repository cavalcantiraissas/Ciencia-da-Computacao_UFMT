int fsoma(int n);
int main();

begin
end

int fsoma(int n) begin
    int n1;
    int r;
    r = 0;
    if (n > 0) {
        n1 = n - 1;
        r = fsoma(n1);
        r = r + n;
    }
    return r;
end

int main() begin
    int r;
    r = fsoma(5);
    write r;
    return 0;
end
