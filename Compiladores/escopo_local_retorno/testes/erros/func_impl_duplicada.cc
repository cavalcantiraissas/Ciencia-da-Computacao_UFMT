int mostra();
int main();

begin
end

int mostra() begin
    write "a";
    return 0;
end

int mostra() begin
    write "b";
    return 1;
end

int main() begin
    mostra();
    return 0;
end
