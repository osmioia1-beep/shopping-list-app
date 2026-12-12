# Shopping List em Render Static Site

A versão online mantém a interface React. O Supabase Auth mantém as contas e o UUID de cada utilizador. O navegador usa a Data API, com RLS para leituras e RPC para as operações que exigem transações ou permissões específicas. Os sinais privados Realtime continuam a usar os triggers e canais existentes.

## Configuração da compilação

Em `frontend`, instalar com `npm ci` e compilar com `npm run build`. Definir as seguintes variáveis para o site estático.

| Variável | Valor |
| --- | --- |
| `VITE_DATA_API` | `supabase` |
| `VITE_SUPABASE_URL` | URL pública do projeto Supabase do ambiente |
| `VITE_SUPABASE_PUBLISHABLE_KEY` | Chave pública do mesmo projeto |
| `SKIP_INSTALL_DEPS` | `true` no Render, porque o build já corre `npm ci` |

O build tradicional usa o adaptador Express. O ficheiro `render.static.yaml` é um Blueprint separado, com raiz em `frontend`, publicação de `dist` e rewrite para `/index.html`, incluindo a rota dos convites. Criar o novo serviço a partir da branch de migração. Confirmar no Supabase os Redirect URLs da origem de teste e da origem final. As credenciais de ligação ao PostgreSQL e chaves administrativas pertencem ao ambiente de servidor.

## Validação isolada

1. Preparar um Supabase local vazio. Criar as tabelas legadas com `supabase/tests/shopping_list_baseline.sql`, depois aplicar `supabase/migrations/*.sql` por ordem. O bootstrap destina-se exclusivamente a uma base descartável.
2. Executar `shopping_list_static_api.sql` e `shopping_list_realtime_revocation.sql` com um utilizador de administração sobre a base de teste. Os testes usam fixtures em transações revertidas no fim.
3. Servir o build estático do frontend com o Supabase local. Verificar login e confirmação, dispositivos distintos, convites, permissões, remoção de acesso, categorias, unidades, histórico, partilha e PDF. Confirmar nas ferramentas do navegador que os pedidos de dados seguem para o Supabase. Comparar a versão Express e a estática no mesmo Android e rede, incluindo arranque após inatividade.
4. Registar o consumo atual do Render e Supabase antes de publicar o piloto. Primeiro validar a aplicação com apenas utilizadores sintéticos. Uma pré-produção pública requer um projeto Supabase acessível a partir da Internet e separado de produção.

## Publicação e reversão

Aplicar apenas a migração nova e aditiva sobre o catálogo de produção verificado, depois de testar o restauro e confirmar a paridade no ambiente isolado. Configurar a nova origem para Auth e convites, publicar o Static Site e preservar o endereço e o deploy atuais do Express. Os convites existentes mantêm os tokens da mesma base. Os links antigos continuam a entrar pelo Web Service enquanto estiver disponível. A mudança de origem pode exigir nova autenticação no navegador.

Para reverter, voltar a indicar o endereço antigo e manter a migração aditiva durante a janela de rollback. O serviço anterior lê as mesmas tabelas e conserva os dados sincronizados. Ensaiar a remoção dos grants e RPC da migração antes de qualquer limpeza posterior. As duas origens devem permanecer operacionais até concluir a validação de rotas e convites.

## Regras de dados

O titular em `lists.owner_id` é o proprietário canónico. A gestão de membros preserva os papéis de proprietário delegado, editor e leitor. O proprietário canónico mantém o seu papel e os convites por link atribuem apenas acesso de editor ou leitor. A aceitação de um convite bloqueia o token durante o consumo. A alteração do estado de compra e a escrita no histórico pertencem à mesma transação. As permissões são verificadas com a identidade JWT e a pertença atual à lista.
