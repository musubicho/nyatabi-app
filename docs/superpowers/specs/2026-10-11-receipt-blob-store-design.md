# 小票图片改为按内容寻址存储

日期：2026-10-11

## 背景

小票图片现在按 `Receipts/<小票 id>/original`、`image.jpg`、`original-2`… 存放，文件身份等于小票 id，`receipt` 行里没有任何文件引用。同一张图要被两条小票记录引用就只能复制目录。接下来要做的「把消费移到另一个账本」需要在目标账本新建一条小票记录并指向同一批图片，所以先把存储改成平铺、按哈希引用。

相关事实：

- 小票图片不同步给其他成员，同步内容只有 `receipt` 行；图片只在本机和备份里。
- `receiptFile(receiptId)` 标记「这张小票的图在本机上，备份时必须带显示图」。
- 每页两个文件：`original`（原图，可在「存储空间」里清掉）和 `image.jpg`（显示图）。一张小票最多 4 页。

## 目标

- 图片文件平铺存放，以 SHA-256 命名；数据库用哈希引用。
- 多条小票记录可以引用同一个文件，不复制。
- 同步协议不变。

不在范围内：聊天图片（`Attachments/`、`messageImage`）不动。文件库做成通用的，以后可以把聊天图片搬进来。

## 设计

### 文件库

新文件 `Packages/LedgerKit/Sources/LedgerPersistence/BlobStore.swift`，一个只管文件的类型，不碰数据库：

- 目录：`<数据库所在目录>/Blobs/<sha256 小写十六进制>`，平铺，无扩展名。
- `put(_ data: Data) throws -> String`：算哈希；文件已存在则直接返回，否则原子写入。
- `url(_ hash: String) -> URL`、`data(_ hash: String) throws -> Data`、`exists(_ hash: String) -> Bool`、`remove(_ hash: String)`。
- `LedgerStore` 新增 `blobDirectory`，`onDisk(at:)` 里和 `Receipts`、`Attachments` 同级创建；`inMemory` 用临时目录，和现在两个目录的做法一致。

### 表

新迁移 `receipt-blobs-v1`：

```sql
CREATE TABLE receiptPage (
  receiptId INTEGER NOT NULL REFERENCES receipt(id) ON DELETE CASCADE,
  page INTEGER NOT NULL,
  imageHash TEXT NOT NULL,
  imageBytes INTEGER NOT NULL,
  originalHash TEXT,
  originalBytes INTEGER,
  PRIMARY KEY (receiptId, page)
);
CREATE INDEX receiptPage_on_imageHash ON receiptPage(imageHash);
CREATE INDEX receiptPage_on_originalHash ON receiptPage(originalHash);
DROP TABLE receiptFile;
```

- `receiptPage` 只在本机，不加入 `SyncEntity`，不进任何同步内容。
- 「本机有这张小票的图」= 存在 `receiptPage` 行，取代 `receiptFile`。`LedgerStore.init` 里按首个 action 的 actor 回填 `receiptFile` 的那段删掉。
- `receiptPage` 加入 `backup-v1` 那组备份修订触发器的同类触发器，这样图片引用变化会让备份修订号前进，`markFilesChanged()` 在清原图处不再需要手动调用。

### 回收

- 引用判断靠查询：`SELECT EXISTS(SELECT 1 FROM receiptPage WHERE imageHash = ? OR originalHash = ?)`，不存计数列。
- 清原图、删小票页之后，对涉及的哈希逐个判断，无引用则删文件。
- 启动时扫一遍 `Blobs/`，删掉没有任何 `receiptPage` 引用的文件，和 `sweepImageFiles` 同一时机、同样的前提（此时没有并发写入）。
- 写入顺序保持「先写文件，再提交行」；提交失败时只删本次新写入且仍无引用的文件。

### 迁移现有文件

迁移器签名从 `migrator(attachmentDirectory:)` 扩成同时拿到 `receiptDirectory` 和 `blobDirectory`（现有迁移里已经有在迁移中写附件文件的先例）。`receipt-blobs-v1` 对每条 `receipt`：

1. 按 `ReceiptPage.count(in:)` 的规则数出页数。
2. 每页的 `image.jpg` 和 `original`（若存在）读出、`put` 进 `Blobs/`，写一行 `receiptPage`。只有原图没有显示图的页，用原图的哈希填 `imageHash`（现有读取代码在显示图缺失时本来就回落到原图）。
3. 迁移事务提交后删除 `Receipts/` 目录。

没有目录的小票（别的设备创建的）不产生 `receiptPage` 行。

### 读写接口

`ReceiptStore`：

- `saveReceipt(ledgerId:pages:)`：每页 `put` 两次，事务里插入 `receipt` 和 `receiptPage`。
- `receiptImage(id:original:page:)`、`receiptImages(id:original:)`：查 `receiptPage` 取哈希再读文件。签名和「文件不存在则抛错」的行为不变，调用方不用改。
- 新增 `hasReceiptOriginal(id:) -> Bool`，替换 `ReceiptPreview.swift` 和 `ReceiptResultViewController.swift` 里手拼 `<id>/original` 路径的两处判断。
- `ReceiptPage.original(_:)`、`image(_:)`、`fileNames`、`count(in:)` 只留给迁移和旧备份校验使用。

`StorageUsage`：

- `receiptOriginals()`：按小票汇总 `originalBytes`；同一个哈希被多张小票引用时只算在最早创建的那张上，避免重复计数。
- `deleteReceiptOriginals(ids:)`：把这些小票的 `originalHash`、`originalBytes` 置空，再回收无引用的文件。

`DebugViewController` 里模拟「远端小票」时删目录的那一处，改成删这张小票的 `receiptPage` 行并回收。

### 备份

- 备份包里小票图片放 `Blobs/<hash>`。`makeBackup` 遍历 `receiptPage` 引用到的去重哈希：显示图必须存在，缺失报 `missingFile`；原图缺失记入 `omittedFiles`。
- 空间预估把 `blobDirectory` 加进遍历的目录。
- `allowedPath` 接受 `Blobs/<64 位十六进制>`。
- `validate`：备份的迁移列表包含 `receipt-blobs-v1` 时，校验每个 `imageHash` 对应的 `Blobs/<hash>` 在清单里，并且文件名等于内容哈希（清单里本来就有每个文件的 sha256）；不包含时沿用现在按 `receiptFile` 和 `Receipts/<id>/image.jpg` 的校验。
- `prepareRestore` 把恢复目录下的 `Receipts`、`Blobs` 传给迁移器，旧格式备份在恢复时由 `receipt-blobs-v1` 就地转换。

保留旧格式备份的恢复是这里唯一的兼容分支。它针对的是用户手里已有的备份文件，不是旧版 App，所以没有按 AGENTS.md「不考虑旧版兼容」去掉。

## 错误处理

- 读图时文件不存在：抛出文件系统错误，和现在一致，调用方已有回落逻辑。
- 迁移中某个文件读不出来：整个迁移失败并回滚，`Receipts/` 目录不删，下次启动重试。
- `put` 写入失败：向上抛，`saveReceipt` 不产生任何行。

## 测试

`Packages/LedgerKit/Tests/LedgerPersistenceTests`：

- 文件库：同内容 `put` 两次只有一个文件；哈希与内容一致。
- 保存与读取：多页小票读回的显示图和原图逐字节一致（现有 `AgentStoreTests` 的用例改为不依赖目录结构）。
- 引用与回收：两张小票引用同一原图，清掉一张后文件还在，都清掉后文件消失；显示图不受清原图影响。
- 启动清扫：`Blobs/` 里放一个无引用文件，重新打开存储后被删。
- 迁移：迁到 `receipt-blobs-v1` 之前的库加 `Receipts/<id>/` 目录，迁移后读到的图不变，旧目录消失，`receiptFile` 不存在。
- 存储占用：共享哈希只计一次。
- 备份：新格式往返；旧格式备份包恢复后图片可读；备份包里缺显示图时校验失败。

`App/Tests` 里 `BackupRuntimeTests`、`ShareImportTests` 只用到 `receiptImage(s)`，预期不用改，跑一遍确认。

## 实现时的调整

- 回收和启动清扫在写事务内完成「查引用 + 删文件」。文件是在引用它的写事务里写入的，回收也必须拿着写锁，否则另一个进程可能在两步之间接手同一个文件。
- 备份清单的 `omittedFiles` 不再包含「别的设备创建、本机没有图的小票」和「原图已被清掉的小票」：前者没有 `receiptPage` 行，后者 `originalHash` 为空，都没有可列出的路径。备份页上「未包含的图片文件」计数因此会比以前小。只有被引用但文件丢失的原图才会计入。
- 新增 `forgetReceiptFiles(id:)`，只有调试页模拟「远端小票」时使用。
- `BackupDataset.pruneOrphans` 清理旧布局时一并删除根目录下的 `Blobs`。
- `Migrations.migrator` 的 `receiptDirectory`、`blobDirectory` 是可选参数；只做结构检查的调用方（备份校验、既有迁移测试）不传，此时迁移只建表不搬文件。
- 「存储空间 → 小票原图」按文件删除：删一项会把所有引用这张原图的小票一起清掉。最初的设计是只清所选小票，结果在模拟器里验证时发现，共用原图的另一张小票会立刻顶上来，列表看起来和删除前一样、空间也没释放。上文「引用与回收」里「清掉一张后文件还在」的描述以此为准作废；显示图不受影响。
