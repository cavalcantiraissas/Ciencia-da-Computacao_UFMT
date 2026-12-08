int positivo(int n);
int main();

begin
end

int positivo(int n) begin
    if (n > 0) {
        return 1;
    }
end

int main() begin
    write positivo(3);
    return 0;
end
