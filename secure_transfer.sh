#!/bin/bash
# 文件名: secure_transfer.sh
# 描述: 使用 rsync 实现并行、断点续传的数据传输，并提供 MD5 完整性校验选项。

# --- 配置区 ---
REMOTE_USER="expuser01"
REMOTE_HOST="data.hpc.sjtu.edu.cn"
REMOTE_DATA_DIR="/lustre/home/acct-exp/expuser01/data/"
LOCAL_DOWNLOAD_DIR="$HOME/download/"
FILE_LIST_TEMP="/tmp/remote_file_list_$$" # 使用PID确保唯一性
PARALLEL_JOBS=10
RSYNC_OPTIONS="-aP" # -a: archive, -P: partial+progress (断点续传)
LOG_FILE="transfer_errors.log"
# --- 配置区结束 ---

# 帮助信息函数
usage() {
    echo "使用方法: $0 [选项]"
    echo "选项:"
    echo "  --transfer        仅执行并行 rsync 数据传输。"
    echo "  --verify-batch    执行传输后，进行【整体 MD5 校验】(比较两个完整的校验和列表)。"
    echo "  --verify-single   执行传输后，进行【单个文件 MD5 校验】(更细致，但可能更慢)。"
    echo "  --full-run        执行传输，并进行【整体 MD5 校验】。"
    echo "  -h, --help        显示此帮助信息。"
    echo ""
    echo "默认行为: --full-run"
    exit 1
}

# --- 核心函数定义 ---

# 1. 数据传输函数
perform_transfer() {
    echo "🐾 检查并创建本地下载目录: ${LOCAL_DOWNLOAD_DIR}"
    mkdir -p "${LOCAL_DOWNLOAD_DIR}"

    echo "🔎 正在从远程主机获取文件列表..."
    # 使用 find 确保只列出文件，并去除前缀目录
    ssh "${REMOTE_USER}@${REMOTE_HOST}" "find ${REMOTE_DATA_DIR} -type f -printf '%P\n'" > "${FILE_LIST_TEMP}"
    
    if [ ! -s "${FILE_LIST_TEMP}" ]; then
        echo "❌ 错误: 未获取到任何文件列表。请检查路径和权限。"
        rm -f "${FILE_LIST_TEMP}"
        return 1
    fi

    echo "📋 成功获取到 $(wc -l < "${FILE_LIST_TEMP}") 个文件列表。"
    echo "🚀 开始并行 ${PARALLEL_JOBS} 组 rsync 传输..."
    
    # 清理旧的错误日志
    rm -f "${LOG_FILE}"

    # 使用 xargs 进行并行传输
    cat "${FILE_LIST_TEMP}" | xargs --max-args=1 --max-procs="${PARALLEL_JOBS}" --replace=% \
        bash -c '
            FILE_ITEM="$1"
            # 完整的远程源路径
            SOURCE="${REMOTE_DATA_DIR}${FILE_ITEM}"
            
            echo "⏳ 正在传输: ${FILE_ITEM}"
            # 注意：使用 --relative 选项以保持子目录结构，这对于 find -printf "%P" 生成的列表很重要
            rsync ${RSYNC_OPTIONS} --relative "${REMOTE_USER}@${REMOTE_HOST}:${SOURCE}" "${LOCAL_DOWNLOAD_DIR}"
            
            if [ $? -ne 0 ]; then
                echo "🚨 传输失败: ${FILE_ITEM} (rsync 退出码: $?)" >> '"${LOG_FILE}"'
                return 1
            else
                echo "✅ 传输完成: ${FILE_ITEM}"
            fi
        ' _ %

    echo "✨ 传输完成！正在检查错误日志..."
    if [ -f "${LOG_FILE}" ] && [ -s "${LOG_FILE}" ]; then
        echo "⚠️ **注意**: 发现传输失败的记录 (${LOG_FILE})。请检查并重试！"
        cat "${LOG_FILE}"
        return 1
    else
        echo "🎉 初步检查未发现传输失败的记录！"
        return 0
    fi
}

# 2. 整体 MD5 校验 (Batch Verification)
# 优点: 快速生成，一次性比较差异； 缺点: 无法立即知道哪个文件失败
verify_batch() {
    echo "🛡️ 正在进行【整体 MD5 校验】..."
    
    REMOTE_MD5_FILE="/tmp/${REMOTE_USER}_before_md5_$$"
    
    echo "⏳ 1. 远程正在生成 MD5 列表..."
    # 使用 md5deep 递归地生成 MD5 列表
    if ! ssh "${REMOTE_USER}@${REMOTE_HOST}" "md5deep -rl ${REMOTE_DATA_DIR} > ${REMOTE_MD5_FILE}"; then
        echo "❌ 远程 MD5 列表生成失败，请检查远程主机的 md5deep 和权限。"
        return 1
    fi

    # 下载远程 MD5 列表
    rsync -aP "${REMOTE_USER}@${REMOTE_HOST}:${REMOTE_MD5_FILE}" "before.md5deep"
    
    echo "⏳ 2. 本地正在生成 MD5 列表..."
    md5deep -rl "${LOCAL_DOWNLOAD_DIR}" > after.md5deep

    echo "⚖️ 3. 比较校验和..."
    # 提取 MD5 值并排序，确保比较的是内容而不是文件路径
    sort before.md5deep | awk '{print $1}' > before_checksums.txt
    sort after.md5deep | awk '{print $1}' > after_checksums.txt

    diff before_checksums.txt after_checksums.txt
    if [ $? -eq 0 ]; then
        echo "💖 校验成功！所有文件 MD5 值完全一致，传输完整可靠！"
        return 0
    else
        echo "💥 校验失败！发现 MD5 值不一致，请检查 diff 结果！"
        return 1
    fi
}

# 3. 单个文件 MD5 校验 (Single File Verification)
# 优点: 精确指出哪个文件校验失败； 缺点: 传输完成后需要再次遍历所有文件进行校验
verify_single() {
    echo "🛡️ 正在进行【单个文件 MD5 校验】..."
    
    # 基于之前生成的 FILE_LIST_TEMP 进行校验
    if [ ! -s "${FILE_LIST_TEMP}" ]; then
        echo "⚠️ 文件列表 (${FILE_LIST_TEMP}) 不存在，请先运行传输步骤或手动生成列表。"
        return 1
    fi
    
    VERIFY_ERROR_LOG="verify_errors.log"
    rm -f "${VERIFY_ERROR_LOG}"
    VERIFY_COUNT=0
    VERIFY_FAIL=0

    # 逐行读取文件列表并校验
    while IFS= read -r FILE_ITEM; do
        VERIFY_COUNT=$((VERIFY_COUNT + 1))
        
        # 远程计算 MD5
        REMOTE_MD5=$(ssh "${REMOTE_USER}@${REMOTE_HOST}" "md5sum ${REMOTE_DATA_DIR}${FILE_ITEM} | awk '{print \$1}'")
        
        # 本地计算 MD5 (需要替换 LOCAL_DOWNLOAD_DIR 中的 REMOTE_DATA_DIR 前缀)
        LOCAL_MD5=$(md5sum "${LOCAL_DOWNLOAD_DIR}${FILE_ITEM}" | awk '{print $1}')
        
        if [ "${REMOTE_MD5}" != "${LOCAL_MD5}" ]; then
            VERIFY_FAIL=$((VERIFY_FAIL + 1))
            echo "❌ 校验失败：${FILE_ITEM} (远程: ${REMOTE_MD5}, 本地: ${LOCAL_MD5})" | tee -a "${VERIFY_ERROR_LOG}"
        else
            echo "✅ 校验通过：${FILE_ITEM}"
        fi
    done < "${FILE_LIST_TEMP}"
    
    echo "--- 校验结果 ---"
    echo "总共校验文件数: ${VERIFY_COUNT}"
    echo "校验失败文件数: ${VERIFY_FAIL}"
    
    if [ "${VERIFY_FAIL}" -eq 0 ]; then
        echo "💖 校验成功！所有文件 MD5 值完全一致，传输完整可靠！"
        return 0
    else
        echo "💥 校验失败！详细信息请查看 ${VERIFY_ERROR_LOG}"
        return 1
    fi
}

# 4. 清理函数
cleanup() {
    echo "🧹 正在清理临时文件..."
    rm -f "before.md5deep" "after.md5deep" "before_checksums.txt" "after_checksums.txt"
    # 清理远程的临时文件 (如果存在)
    ssh "${REMOTE_USER}@${REMOTE_HOST}" "rm -f /tmp/${REMOTE_USER}_before_md5_$$" 2>/dev/null
    rm -f "${FILE_LIST_TEMP}"
}

# --- 主逻辑 ---

# 捕获退出信号，确保清理函数被执行
trap cleanup EXIT

# 默认模式
MODE="--full-run"
if [ "$#" -gt 0 ]; then
    MODE="$1"
fi

case "$MODE" in
    --transfer)
        echo "--- 模式：仅数据传输 ---"
        perform_transfer
        ;;
    --verify-batch)
        echo "--- 模式：整体 MD5 校验 ---"
        verify_batch
        ;;
    --verify-single)
        echo "--- 模式：单个文件 MD5 校验 ---"
        verify_single
        ;;
    --full-run)
        echo "--- 模式：完整运行 (传输 + 整体 MD5 校验) ---"
        if perform_transfer; then
            verify_batch
        else
            echo "⚠️ 传输步骤失败，跳过校验。"
        fi
        ;;
    -h|--help)
        usage
        ;;
    *)
        echo "❌ 无效的选项: $1"
        usage
        ;;
esac

echo "✅ 脚本运行结束啦！喵~"