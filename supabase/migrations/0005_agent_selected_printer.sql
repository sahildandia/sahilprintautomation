-- Support auto-marking the agent's smart-selected physical printer as default on first heartbeat
drop function if exists public.rpc_agent_heartbeat(text, text, jsonb);

create or replace function public.rpc_agent_heartbeat(
  p_token text,
  p_version text,
  p_printers jsonb default '[]'::jsonb,
  p_selected_printer text default null
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_hash text := encode(pg_catalog.sha256(convert_to(p_token, 'UTF8')), 'hex');
  v_agent public.print_agents%rowtype;
  v_paused boolean;
  v_default text;
begin
  select * into v_agent from public.print_agents where token_hash = v_hash and not revoked;
  if not found then return null; end if;

  update public.print_agents
    set last_heartbeat_at = now(), agent_version = left(p_version, 20)
    where id = v_agent.id;

  if jsonb_typeof(p_printers) = 'array' and jsonb_array_length(p_printers) > 0 then
    insert into public.shop_printers(
      shop_id, agent_id, system_name, supports_color, supports_duplex,
      paper_sizes, online, last_status, last_status_at
    )
    select
      v_agent.shop_id,
      v_agent.id,
      left(x->>'name', 200),
      coalesce((x->>'color')::boolean, false),
      coalesce((x->>'duplex')::boolean, false),
      coalesce(array(select jsonb_array_elements_text(x->'paper_sizes')), array['A4']),
      coalesce((x->>'online')::boolean, false),
      left(x->>'status', 100),
      now()
    from (select value as x from jsonb_array_elements(p_printers) limit 30) s
    where coalesce(x->>'name', '') <> ''
    on conflict (shop_id, system_name) do update set
      agent_id = excluded.agent_id,
      supports_color = excluded.supports_color,
      supports_duplex = excluded.supports_duplex,
      paper_sizes = excluded.paper_sizes,
      online = excluded.online,
      last_status = excluded.last_status,
      last_status_at = excluded.last_status_at;
  end if;

  if p_selected_printer is not null
     and trim(p_selected_printer) <> ''
     and not exists(select 1 from public.shop_printers where shop_id = v_agent.shop_id and is_default) then
    update public.shop_printers
      set is_default = true
      where shop_id = v_agent.shop_id and system_name = p_selected_printer;
  end if;

  select auto_print_paused into v_paused from public.shops where id = v_agent.shop_id;
  select system_name into v_default from public.shop_printers
    where shop_id = v_agent.shop_id and is_default limit 1;

  return jsonb_build_object('paused', coalesce(v_paused, false), 'defaultPrinter', v_default);
end $$;
revoke all on function public.rpc_agent_heartbeat(text, text, jsonb, text) from public;
grant execute on function public.rpc_agent_heartbeat(text, text, jsonb, text) to anon, authenticated;
