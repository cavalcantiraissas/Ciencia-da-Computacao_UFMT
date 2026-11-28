int saudacao(string nome);
int main();

begin
end

int saudacao(string nome) begin
    write "ola,";
    write nome;
    return 0;
end

int main() begin
    saudacao("UFMT");
    return 0;
end
