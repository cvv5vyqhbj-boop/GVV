<?php
/* Mesmo site para os dois domínios.
   gvvadveccuritiba.online      → prévia (WhatsApp) do GVV
   qualquer outro (cadastro...) → prévia "Cadastro de membros" e o app mostra só a ficha. */
$host = strtolower(preg_replace('/[^a-z0-9.\-]/i', '', $_SERVER['HTTP_HOST'] ?? ''));
$html = file_get_contents(__DIR__ . '/app.html');
$gvv = strpos($host, 'gvv') !== false || $host === '' || strpos($host, 'localhost') === 0 || strpos($host, '127.0.0.1') === 0;
if (!$gvv || strpos($host, 'cadastro') !== false) {
  $u = 'https://' . $host;
  $og = '  <!--OG-->
  <meta name="description" content="Recadastramento de membros da ADVEC Curitiba. Preencha sua ficha em 3 minutos." />
  <meta property="og:type" content="website" />
  <meta property="og:site_name" content="ADVEC Curitiba" />
  <meta property="og:title" content="Cadastro de Membros · ADVEC Curitiba" />
  <meta property="og:description" content="Recadastramento: preencha sua ficha de membro em 3 minutos." />
  <meta property="og:url" content="' . $u . '/" />
  <meta property="og:image" content="' . $u . '/og-cadastro.png" />
  <meta property="og:image:width" content="1200" />
  <meta property="og:image:height" content="630" />
  <meta name="twitter:card" content="summary_large_image" />
  <meta name="twitter:image" content="' . $u . '/og-cadastro.png" />
  <!--/OG-->';
  $html = preg_replace('/  <!--OG-->.*?<!--\/OG-->/s', $og, $html, 1);
  $html = str_replace('<title>GVV · ADVEC Curitiba</title>', '<title>Cadastro de Membros · ADVEC Curitiba</title>', $html);
  $html = str_replace('<meta name="apple-mobile-web-app-title" content="GVV" />', '<meta name="apple-mobile-web-app-title" content="Cadastro ADVEC" />', $html);
}
header('Content-Type: text/html; charset=utf-8');
header('Cache-Control: no-cache');
echo $html;
