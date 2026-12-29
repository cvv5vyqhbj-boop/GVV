-- Solta as conexões presas do site. Não apaga nem muda nenhum dado.
-- O resultado mostra o que estava preso: mande o print.
NOTIFY pgrst, 'reload schema';
SELECT pg_terminate_backend(pid) AS soltou, usename, state, now() - coalesce(xact_start, state_change) AS ha_quanto_tempo,
       wait_event_type, wait_event, pg_blocking_pids(pid) AS bloqueado_por, left(query, 150) AS consulta
FROM pg_stat_activity
WHERE pid <> pg_backend_pid() AND datname = current_database()
  AND (usename = 'authenticator' OR (state LIKE 'idle in transaction%' AND xact_start < now() - interval '2 minutes'))
ORDER BY 4 DESC;
