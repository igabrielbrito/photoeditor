# Teste de 5 minutos no Lightroom

Objetivo: confirmar como o Lightroom (desktop, aba **Local**) lê os XMP que o
PhotoEditor grava. O resultado define os padrões do app.

1. Copie umas 20 fotos de um culto para uma pasta nova no Mac.
2. No PhotoEditor: **Importar pasta…** → "Usar esta pasta como está",
   com pré-seleção e pré-edição ligadas.
3. Rejeite 2 fotos com **X** e mantenha outras 2 com **P**.
4. No Lightroom, aba **Local**, abra a pasta (sem aplicar preset na importação).

Confira e anote:

- [ ] As fotos aparecem com o preset aplicado?
- [ ] A exposição de cada foto é diferente (uniformização)?
- [ ] As rejeitadas aparecem como **rejeitadas** (bandeira)? Ou só aparece algo como "-1 estrela"?
- [ ] As palavras-chave "PhotoEditor: …" aparecem?
- [ ] Editando uma foto no Lightroom e voltando ao PhotoEditor, apertar **X**
      nela **não** desfaz a sua edição?

Se a marcação de rejeitada não aparecer, mude em **Perfis → Marcações no
Lightroom → Fotos rejeitadas** para "Rótulo vermelho".
