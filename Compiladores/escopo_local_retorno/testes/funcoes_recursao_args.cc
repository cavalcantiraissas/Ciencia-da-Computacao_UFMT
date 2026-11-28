int regressiva(int k);
int dobra(int n);
int main();

begin
end

int regressiva(int k) begin
    int r;
    int k1;
    r = k;
    if (k > 0) {
        k1 = k - 1;
        r = regressiva(k1);
    } else {
        r = 0;
    }
    return r;
end

int dobra(int n) begin
    int r;
    r = n * 2;
    return r;
end

int main() begin
    int n;
    n = 3;
    write regressiva(n);
    n = dobra(n);
    write n;
    return 0;
end
