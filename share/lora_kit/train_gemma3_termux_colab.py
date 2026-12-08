#!/usr/bin/env python3
"""
ZeroG Local LLM Fine-Tuning & ARMv8.2 Quantization Pipeline (Google Colab T4 / GPU).

1. Fine-tunes google/gemma-3-1b-it with LoRA (Unsloth + TRL SFTTrainer) on train_termux.jsonl.
2. Merges LoRA weights into BF16/F16 GGUF.
3. Builds an importance matrix (imatrix.dat) from imatrix_corpus.txt using llama.cpp.
4. Quantizes to Q4_0 (fastest on Snapdragon 695 Kryo Gold ARMv8.2 asimddp with online repacking)
   and optionally Q4_K_M.

Usage in Google Colab (Runtime -> GPU T4):
    !pip install -q unsloth trl datasets
    # Upload train_termux.jsonl and imatrix_corpus.txt to /content/
    !python3 train_gemma3_termux_colab.py
"""

import json
import os
import subprocess
from pathlib import Path

from datasets import Dataset
from trl import SFTConfig, SFTTrainer
from unsloth import FastModel
from unsloth.chat_templates import get_chat_template, train_on_responses_only

BASE_MODEL = os.environ.get("BASE_MODEL", "unsloth/gemma-3-1b-it")
TRAIN_JSONL = Path(os.environ.get("TRAIN_JSONL", "train_termux.jsonl"))
IMATRIX_CORPUS = Path(os.environ.get("IMATRIX_CORPUS", "imatrix_corpus.txt"))
OUT_DIR = Path(os.environ.get("OUT_DIR", "zerog_gemma3_out"))
MAX_SEQ_LEN = int(os.environ.get("MAX_SEQ_LEN", "2048"))
EPOCHS = int(os.environ.get("EPOCHS", "4"))


def load_jsonl_dataset(path: Path, tokenizer) -> Dataset:
    rows = []
    with path.open("r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            obj = json.loads(line)
            msgs = obj.get("messages", [])
            if len(msgs) >= 2:
                text = tokenizer.apply_chat_template(
                    msgs, tokenize=False, add_generation_prompt=False
                )
                rows.append({"text": text})
    if not rows:
        raise RuntimeError(f"No valid training rows found in {path}")
    print(f"Loaded {len(rows)} training examples from {path}")
    return Dataset.from_list(rows)


def run_cmd(cmd: list[str]) -> None:
    print("+", " ".join(cmd))
    subprocess.run(cmd, check=True)


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    model, tokenizer = FastModel.from_pretrained(
        model_name=BASE_MODEL,
        max_seq_length=MAX_SEQ_LEN,
        load_in_4bit=False,
        load_in_8bit=False,
        full_finetuning=False,
    )

    model = FastModel.get_peft_model(
        model,
        finetune_vision_layers=False,
        finetune_language_layers=True,
        finetune_attention_modules=True,
        finetune_mlp_modules=True,
        r=16,
        lora_alpha=32,
        lora_dropout=0.05,
        bias="none",
        random_state=42,
    )

    tokenizer = get_chat_template(tokenizer, chat_template="gemma-3")
    dataset = load_jsonl_dataset(TRAIN_JSONL, tokenizer)

    trainer = SFTTrainer(
        model=model,
        tokenizer=tokenizer,
        train_dataset=dataset,
        args=SFTConfig(
            dataset_text_field="text",
            packing=False,
            per_device_train_batch_size=2,
            gradient_accumulation_steps=2,
            warmup_ratio=0.05,
            num_train_epochs=EPOCHS,
            learning_rate=2e-4,
            logging_steps=10,
            optim="adamw_8bit",
            weight_decay=0.01,
            lr_scheduler_type="cosine",
            seed=42,
            output_dir=str(OUT_DIR / "checkpoints"),
            report_to="none",
        ),
    )

    trainer = train_on_responses_only(
        trainer,
        instruction_part="<start_of_turn>user\n",
        response_part="<start_of_turn>model\n",
    )

    trainer.train()

    lora_dir = OUT_DIR / "lora_adapter"
    model.save_pretrained(str(lora_dir))
    tokenizer.save_pretrained(str(lora_dir))

    # Export merged F16 GGUF via Unsloth
    f16_prefix = str(OUT_DIR / "gemma-3-1b-it-zerog")
    model.save_pretrained_gguf(
        f16_prefix,
        tokenizer,
        quantization_method="f16",
    )

    f16_candidates = [p for p in OUT_DIR.rglob("*.gguf") if "f16" in p.name.lower()]
    if not f16_candidates:
        print("F16 GGUF exported; locate the generated .gguf and run llama-imatrix + llama-quantize.")
        return

    f16_gguf = f16_candidates[0]
    imatrix_file = OUT_DIR / "imatrix.dat"
    q4_0_gguf = OUT_DIR / "gemma-3-1b-it-zerog-Q4_0.gguf"

    # Build imatrix & quantize to ARMv8.2-optimal Q4_0 if llama.cpp binaries are available
    if IMATRIX_CORPUS.exists() and subprocess.run(["which", "llama-imatrix"], capture_output=True).returncode == 0:
        run_cmd([
            "llama-imatrix",
            "-m", str(f16_gguf),
            "-f", str(IMATRIX_CORPUS),
            "-o", str(imatrix_file),
            "--chunks", "64",
        ])
        run_cmd([
            "llama-quantize",
            "--imatrix", str(imatrix_file),
            str(f16_gguf),
            str(q4_0_gguf),
            "Q4_0",
        ])
        print(f"DONE! Copy {q4_0_gguf} to ~/.local/share/microagy/gemma-3-1b-it-zerog-Q4_0.gguf on Termux.")
    else:
        print(
            "Merged F16 GGUF ready at:", f16_gguf,
            "\nBuild llama.cpp (llama-imatrix & llama-quantize) and run:\n"
            f"  llama-imatrix -m {f16_gguf} -f {IMATRIX_CORPUS} -o {imatrix_file} --chunks 64\n"
            f"  llama-quantize --imatrix {imatrix_file} {f16_gguf} {q4_0_gguf} Q4_0",
        )


if __name__ == "__main__":
    main()
