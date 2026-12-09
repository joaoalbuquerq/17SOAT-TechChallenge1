-- A Lambda de autenticação por CPF precisa saber se o cliente pode acessar o sistema.
-- Clientes já cadastrados continuam ativos; o DEFAULT mantém compatíveis os pods da
-- versão anterior, que não conhecem a coluna e não a informam no INSERT.
ALTER TABLE cliente ADD COLUMN ativo BOOLEAN NOT NULL DEFAULT TRUE;
