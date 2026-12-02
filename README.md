<p align="center"><img src="docs/icon.png" width="128" alt="Ícone do PSD para PNG"></p>

<h1 align="center">PSD para PNG</h1>

<p align="center">Arraste seus PSDs. Receba PNGs. Sem abrir o Photoshop.</p>

<p align="center"><a href="https://YamamotoDesigner.github.io/psd-para-png/"><b>Site</b></a> · <a href="https://github.com/YamamotoDesigner/psd-para-png/releases/latest/download/PSD-para-PNG.dmg"><b>Baixar para Mac</b></a></p>

---

App nativo para macOS que converte arquivos `.psd` (e `.psb`) em `.png` na hora. Arraste arquivos ou pastas inteiras para a janela, ou solte em cima do ícone no Dock, e o PNG é salvo ao lado de cada original.

## Recursos

- Conversão instantânea, vários arquivos em paralelo
- Aceita pastas (inclusive subpastas)
- PNG salvo na mesma pasta do PSD, mantendo DPI e perfil de cor
- Funciona soltando arquivos no ícone do Dock
- Opção "Manter na frente" para arrastar direto do Finder
- Apple Silicon e Intel · macOS 13 ou mais recente
- 100% local: nada é enviado para a internet

## Instalar

1. Baixe o [**PSD-para-PNG.dmg**](https://github.com/YamamotoDesigner/psd-para-png/releases/latest/download/PSD-para-PNG.dmg)
2. Abra e arraste **PSD para PNG** para **Aplicativos**
3. Na primeira vez, o macOS avisa que não consegue verificar o desenvolvedor (o app não é assinado pela Apple). Vá em **Ajustes do Sistema › Privacidade e Segurança** e clique em **Abrir Mesmo Assim**.

## Compilar você mesmo

Requer as Ferramentas de Linha de Comando da Apple (`xcode-select --install`).

- `Instalar.command`: compila e instala em Aplicativos
- `Criar DMG.command`: compila (universal) e gera `PSD-para-PNG.dmg`

Cada tag `v*` enviada ao GitHub gera o DMG automaticamente e o publica em Releases.

## Observação

O app usa a imagem composta salva dentro do PSD. Ela existe quando o arquivo é salvo com **"Maximizar compatibilidade"** ligado (padrão do Photoshop). Se estiver desligado, o app avisa na lista.
