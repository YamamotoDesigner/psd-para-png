<p align="center"><img src="docs/icon.png" width="128" alt="Ícone do PSD para PNG"></p>

<h1 align="center">PSD para PNG</h1>

<p align="center">Arraste até a borda da tela. Sai PNG. Para Mac e Windows.</p>

<p align="center"><a href="https://yamamotodesigner.github.io/psd-para-png/"><b>Site</b></a> · <a href="https://github.com/YamamotoDesigner/psd-para-png/releases/latest/download/PSD-para-PNG.dmg"><b>Baixar para Mac</b></a> · <a href="https://github.com/YamamotoDesigner/psd-para-png/releases/latest/download/PSD-para-PNG.exe"><b>Baixar para Windows</b></a></p>

---

Um app que fica escondido na borda da tela. Arraste PSDs (ou pastas) até o canto esquerdo ou direito: uma ilha aparece, você solta, e os PNGs são salvos na mesma pasta dos originais.

## Como funciona

- **PSD sem pranchetas** → `arquivo.png` ao lado do PSD.
- **PSD com fatias** (ferramenta Fatia) → pasta `arquivo/` com um PNG por fatia sua, usando o nome de cada uma no Photoshop (sem nome: `arquivo_01`, `arquivo_02`… como no Photoshop). Fatias automáticas são ignoradas.
- **PSD com pranchetas** → pasta `arquivo/` com um PNG por prancheta, usando o nome de cada uma no Photoshop.
- **Ilha lateral**: escondida o tempo todo; aparece só quando você arrasta arquivos até a borda esquerda ou direita da tela.
- **Widget** (opcional): um quadrado na área de trabalho para soltar arquivos. Ative pelo ícone do app.
- O app fica na **barra de menus** (Mac) ou na **bandeja** perto do relógio (Windows): mostrar a ilha, widget, abrir ao iniciar, sair.
- **Atualização automática**: o app procura versão nova ao abrir e a cada 6 horas, troca sozinho e reabre (dá para desligar no menu).
- Tudo local, vários arquivos em paralelo, sem precisar do Photoshop.

## Instalar

### Mac (macOS 13+, Apple Silicon e Intel)
1. Baixe o [**PSD-para-PNG.dmg**](https://github.com/YamamotoDesigner/psd-para-png/releases/latest/download/PSD-para-PNG.dmg), abra e arraste o app para **Aplicativos**.
2. Na primeira vez: **Ajustes do Sistema › Privacidade e Segurança › Abrir Mesmo Assim** (o app não tem assinatura paga da Apple).

### Windows (10 e 11, 64 bits)
1. Baixe o [**PSD-para-PNG.exe**](https://github.com/YamamotoDesigner/psd-para-png/releases/latest/download/PSD-para-PNG.exe) e abra. Não precisa instalar.
2. Se aparecer "O Windows protegeu o computador": **Mais informações › Executar assim mesmo**.

## Observação

O app usa a imagem final que o Photoshop salva dentro do PSD. Ela existe quando o arquivo é salvo com **"Maximizar compatibilidade"** ligado (padrão do Photoshop). As pranchetas e fatias são recortadas dessa imagem, então o resultado é idêntico ao que o Photoshop mostra, sempre em 1x.

## Código

- Mac: `PSDtoPNG.swift` (SwiftUI + AppKit + ImageIO). `Instalar.command` compila e instala; `Criar DMG.command` gera o DMG.
- Windows: `windows/` (WPF + Magick.NET). `dotnet publish windows/PSDparaPNG.csproj -c Release`.
- Testes: a cada envio, o GitHub compila os dois apps e exporta os PSDs de `tests/fixtures/`, comparando cada PNG com uma referência independente (`tests/verify.py`).
- Cada tag `v*` publica o DMG e o .exe em Releases.
