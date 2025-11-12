import argparse
import os
import re

def query_sequence_from_txt(txt_file: str):
    """
    从原始 .txt 日志文件中，根据 sample 值查询对应的氨基酸序列。
    txt_file: 包含多条记录和序列的日志文件路径。
    """
    if not os.path.exists(txt_file):
        raise FileNotFoundError(f"日志文件未找到: {txt_file}\n请检查路径是否正确。")

    # 正则匹配 header，捕获 sample
    header_pattern = re.compile(r"^>T=[\d\.]+,\s*sample=(?P<sample>\d+),")
    sequences = {}

    with open(txt_file, 'r', encoding='utf-8') as f:
        lines = f
        prev_sample = None
        for line in lines:
            line = line.strip()
            m = header_pattern.match(line)
            if m:
                prev_sample = int(m.group('sample'))
            elif prev_sample is not None and line and not line.startswith('>'):
                # 第一行非 header 的行视为序列
                sequences[prev_sample] = line
                prev_sample = None  # 重置，等待下一个 header

    if not sequences:
        raise ValueError(f"在文件 {txt_file} 中未找到任何序列数据。")

    # 交互式查询
    while True:
        inp = input("请输入要查询的 sample 值（或按 Enter 退出）: ").strip()
        if inp == '':
            print("退出查询。")
            break
        if not inp.isdigit():
            print("请输入有效的整数 sample 值。")
            continue
        sample_val = int(inp)
        seq = sequences.get(sample_val)
        if seq:
            print(f"sample={sample_val} 的氨基酸序列: {seq}")
        else:
            print(f"未在文件中找到 sample={sample_val} 的序列，请确认 sample 值是否正确。")

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='从原始 txt 文件中按 sample 查询序列')
    parser.add_argument('-f', '--file', default=r'C:\Users\wangx\Desktop\fold2.txt', help='原始日志 txt 文件路径')
    args = parser.parse_args()
    query_sequence_from_txt(args.file)
