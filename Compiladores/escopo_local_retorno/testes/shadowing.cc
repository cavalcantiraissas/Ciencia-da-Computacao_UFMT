int x;
float metade(int n);
int main();

begin
    x = 7;
end

float metade(int n) begin
    float x;
    x = n / 2.0;
    write x;
    return x;
end

int main() begin
    write x;
    write metade(5);
    write x;
    return 0;
end
