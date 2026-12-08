# Дообучение весов локальной модели (`Gemma-3-1B-IT` → `ZeroG Termux Q4_0`)

Комплект в `~/taskmgr/share/lora_kit/` содержит всё необходимое для переписывания весов (LoRA SFT) и оптимального квантования `imatrix + Q4_0` под **POCO X4 Pro 5G (Snapdragon 695, Kryo Gold ARMv8.2 `asimddp`)**.

## Состав комплекта
* `train_termux.jsonl` — очищенный SFT-датасет (`В:/О:` из 6 шардов знаний + ReAct v2 JSON + очищенные сессии Antigravity, без секретов).
* `imatrix_corpus.txt` — калибровочный корпус для `llama-imatrix` (сохраняет точность на командах Termux, ZeroG, CodeSpeak и русском языке при 4-битном сжатии).
* `train_gemma3_termux_colab.py` — готовый скрипт обучения и экспорта для Google Colab (GPU T4) или ПК с GPU.
* Обновить датасет после новых сессий:
  ```bash
  agy-codespeak-export && agy-lora-dataset
  ```

## Шаги запуска в Google Colab (GPU T4, ~10–15 минут)
1. Создай блокнот в Google Colab (`Runtime → Change runtime type → T4 GPU`).
2. Загрузи в `/content/` три файла из `~/taskmgr/share/lora_kit/`:
   * `train_termux.jsonl`
   * `imatrix_corpus.txt`
   * `train_gemma3_termux_colab.py`
3. Выполни в ячейке:
   ```bash
   !pip install -q unsloth trl datasets
   !python3 train_gemma3_termux_colab.py
   ```
4. Скачай готовый `gemma-3-1b-it-zerog-Q4_0.gguf` (~650–700 МБ) на смартфон в `/sdcard/Download/`.

## Установка и активация в Termux
```bash
# 1. Скопировать веса из /sdcard в $HOME (на /sdcard запускать нельзя)
cp /sdcard/Download/gemma-3-1b-it-zerog-Q4_0.gguf ~/.local/share/microagy/

# 2. Проверить пресет [zerog-q4_0] (уже прописан в ~/.config/zerog/models.ini)
0g ai daemon stop
0g ai ask --model=zerog-q4_0 "какой командой запустить аудит безопасности?"

# 3. Замерить прирост скорости на Kryo Gold (CPU 6,7)
taskset -c 6,7 llama-bench -m ~/.local/share/microagy/gemma-3-1b-it-zerog-Q4_0.gguf -t 2 -p 128 -n 32 -r 2 -fa 1
```
