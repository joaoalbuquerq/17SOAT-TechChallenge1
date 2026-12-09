-- A fila de O.S. em andamento filtra por status e ordena pela data de abertura.
-- O índice composto também atende consultas só por status_id, por isso o índice
-- simples da V1 se torna redundante.
CREATE INDEX idx_ordem_servico_status_data_abertura ON ordem_servico (status_id, data_abertura);
DROP INDEX IF EXISTS idx_ordem_servico_status;
