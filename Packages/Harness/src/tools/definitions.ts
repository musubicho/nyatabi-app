export interface ToolDefinition {
  name: string;
  label: string;
  description: string;
  parameters: Record<string, unknown>;
}

export const expenseSchema = {
  "type": "object",
  "additionalProperties": false,
  "required": [
    "merchant",
    "amount",
    "currency",
    "payer"
  ],
  "properties": {
    "items": {
      "type": "array",
      "minItems": 1,
      "description": "同一张账单的商品明细；识别小票时必须逐项填写，即使所有商品均摊也保留明细，所有项目金额之和必须等于 amount。票面明确的优惠折扣用负数项目保留，不要为了已明确的优惠后实付金额追问；已含税不另加税费项目，现金找零不计为项目。省略时按单项目记账",
      "items": {
        "type": "object",
        "additionalProperties": false,
        "required": [
          "name",
          "amount"
        ],
        "properties": {
          "amount": {
            "type": "string",
            "description": "该项目金额，原币主单位的十进制字符串"
          },
          "consumers": {
            "type": "array",
            "description": "承担该商品的成员，可根据用户原话和明确的上下文指代解析；单人独享填一人，共享填多人。无分摊要求时省略会沿用顶层 consumers（再省略表示全员）；有归属要求但指代不明时先追问，不要猜测或默认填付款人",
            "items": {
              "type": "string"
            }
          },
          "name": {
            "type": "string",
            "description": "项目名称"
          },
          "quantity": {
            "type": "integer",
            "minimum": 1,
            "description": "该行商品数量，小票可辨认时填写；amount 仍为该行小计，不是单价"
          }
        }
      }
    },
    "amount": {
      "type": "string",
      "description": "实付总金额（扣除票面明确折扣后），含税金额不再加税，现金实收和找零不是消费金额；原币主单位的十进制字符串，如 \"9700\" 或 \"12.50\""
    },
    "category": {
      "type": "string",
      "description": "分类。优先用系统提示里列出的已有分类，没有合适的才新建"
    },
    "consumers": {
      "type": "array",
      "description": "整笔或未单独指定分摊人的项目由这些成员平摊；省略表示全员",
      "items": {
        "type": "string"
      }
    },
    "currency": {
      "type": "string",
      "description": "小票实际支付的 ISO 4217 币种，如 JPY、CNY、USD。账本支持多币种，默认币种不是限制；缺少汇率也应按小票原币生成卡片，确认时由 App 处理汇率，不要要求用户改成人民币"
    },
    "ends_at": {
      "type": "string",
      "description": "跨天消费（住宿、租车）的结束时间 yyyy-MM-ddTHH:mm，如入住 9/15 退房 9/18；普通消费省略"
    },
    "merchant": {
      "type": "string",
      "description": "商户或事项名称"
    },
    "note": {
      "type": "string",
      "description": "备注"
    },
    "occurred_at": {
      "type": "string",
      "description": "消费时间 yyyy-MM-ddTHH:mm（本地时间），省略表示现在"
    },
    "original_amount": {
      "type": "string",
      "description": "实际支付币种与标价币种不同时（如支付宝按人民币扣款、标价日元），填标价金额；amount/currency 填实际支付"
    },
    "original_currency": {
      "type": "string",
      "description": "标价币种 ISO 代码，与 original_amount 同时填写"
    },
    "payer": {
      "type": "string",
      "description": "付款的成员名，必须是账本成员之一"
    },
    "place": {
      "type": "object",
      "additionalProperties": false,
      "required": [
        "name"
      ],
      "description": "消费地点线索",
      "properties": {
        "address": {
          "type": "string",
          "description": "地址，含 〒；取自小票、用户原话，或联网搜索确认的唯一结果，不要编造"
        },
        "area": {
          "type": "string",
          "description": "城市或街区，如「京都 下京区」，可以根据住宿和当天其他消费推断，但要写在 area 里，不要冒充分店名"
        },
        "branch": {
          "type": "string",
          "description": "分店名，如「京都四条河原町店」「ラスカ熱海店」；取自小票、用户原话，或联网搜索确认的唯一结果，不要编造"
        },
        "name": {
          "type": "string",
          "description": "店名，不含分店"
        },
        "phone": {
          "type": "string",
          "description": "电话，只能从用户原话或小票里抠，不要编造"
        }
      }
    },
    "receipt_id": {
      "type": "string",
      "description": "对应上下文中小票的编号。根据小票记账或澄清后继续记账时填写，必须照抄上下文提供的编号；普通文本消费省略"
    },
    "shares": {
      "type": "array",
      "minItems": 1,
      "description": "按指定金额分摊（不均分）时填写，每人承担的金额之和必须等于 amount；与 items、consumers 互斥",
      "items": {
        "type": "object",
        "additionalProperties": false,
        "required": [
          "member",
          "amount"
        ],
        "properties": {
          "amount": {
            "type": "string",
            "description": "该成员承担的金额，原币主单位的十进制字符串"
          },
          "member": {
            "type": "string",
            "description": "成员名"
          }
        }
      }
    }
  }
};

export const repaymentSchema = {
  "type": "object",
  "additionalProperties": false,
  "required": [
    "from",
    "to",
    "amount",
    "currency"
  ],
  "properties": {
    "amount": {
      "type": "string",
      "description": "金额，主单位十进制字符串"
    },
    "currency": {
      "type": "string",
      "description": "ISO 4217 币种代码，通常是账本结算币种"
    },
    "from": {
      "type": "string",
      "description": "给钱（还款）的成员名"
    },
    "note": {
      "type": "string",
      "description": "备注，如 微信转账"
    },
    "to": {
      "type": "string",
      "description": "收钱的成员名"
    }
  }
};

const planPlaceSchema = (description: string) => ({
  type: 'object',
  additionalProperties: false,
  required: ['name'],
  description,
  properties: {
    name: { type: 'string', description: '地点名，如酒店、餐厅、机场航站楼' },
    branch: { type: 'string', description: '分店名，只能从原话或截图里抠' },
    address: { type: 'string', description: '地址，只能从原话或截图里抠' },
    area: { type: 'string', description: '城市或街区' },
  },
});

export const planSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['kind', 'title'],
  properties: {
    kind: { type: 'string', enum: ['flight', 'train', 'bus', 'lodging', 'meal', 'sight', 'other'], description: '行程类型' },
    title: { type: 'string', description: '标题：航班号或车次、酒店名、餐厅名、景点名' },
    startDate: { type: 'string', description: '开始日期 yyyy-MM-dd；住宿是入住日' },
    startTime: { type: 'string', description: '开始时刻 HH:mm，当地时间' },
    endDate: { type: 'string', description: '结束日期 yyyy-MM-dd；住宿是退房日，交通是到达日' },
    endTime: { type: 'string', description: '结束时刻 HH:mm，当地时间' },
    timeZone: { type: 'string', description: '开始时间的 IANA 时区，和旅行默认时区相同时省略' },
    endTimeZone: { type: 'string', description: '结束时间的 IANA 时区，和开始相同时省略' },
    confirmation: { type: 'string', description: '航班号、座位、订单号等' },
    note: { type: 'string', description: '其他需要记下的细节' },
    place: planPlaceSchema('地点；交通是出发地'),
    endPlace: planPlaceSchema('只给交通用：到达地'),
  },
} as const;

export const plansSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['plans'],
  properties: {
    plans: {
      type: 'array',
      minItems: 1,
      maxItems: 8,
      description: '要加入行程的 plan；没有日期的是「想去」',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['kind', 'title'],
        properties: {
          kind: { type: 'string', enum: ['flight', 'train', 'bus', 'lodging', 'meal', 'sight', 'other'], description: '行程类型' },
          title: { type: 'string', description: '标题：景点名、餐厅名、酒店名、航班号或车次' },
          place: {
            type: 'object',
            additionalProperties: false,
            required: ['name'],
            description: '地点，用于之后在地图上找到它',
            properties: {
              name: { type: 'string', description: '地点名' },
              area: { type: 'string', description: '城市或街区，如「本部」「那霸」' },
            },
          },
          note: { type: 'string', description: '一句话：需要预约、最后入场时间、休息日等' },
          startDate: { type: 'string', description: '日期 yyyy-MM-dd；想去的不填' },
          startTime: { type: 'string', description: '开始时刻 HH:mm，当地时间' },
          endDate: { type: 'string', description: '结束日期 yyyy-MM-dd，跨天时填' },
          endTime: { type: 'string', description: '结束时刻 HH:mm，当地时间' },
        },
      },
    },
  },
} as const;

export const ledgerSchema = {
  "type": "object",
  "additionalProperties": false,
  "required": [
    "name",
    "currency",
    "members"
  ],
  "properties": {
    "cover": {
      "type": "string",
      "enum": [
        "snow",
        "camping",
        "island",
        "hotpot",
        "cake",
        "beer",
        "apartment",
        "couple",
        "family",
        "football",
        "hongbao",
        "cart",
        "fuji",
        "city",
        "suitcase",
        "notebook"
      ],
      "description": "账本封面，按账本主题选最贴切的一个：fuji 日本；city 城市观光；island 海岛海边；snow 滑雪雪山；camping 露营徒步；suitcase 其他旅行出差；hotpot 聚餐；cake 生日派对；beer 聚会团建；apartment 合租室友；couple 情侣；family 家庭；football 运动球队；hongbao 份子礼金；cart 拼单团购；notebook 其他"
    },
    "currency": {
      "type": "string",
      "description": "记账币种 ISO 4217 代码，如 JPY"
    },
    "endsOn": {
      "type": "string",
      "description": "结束日期 yyyy-MM-dd"
    },
    "members": {
      "type": "array",
      "description": "同行成员的名字，不含用户自己",
      "items": {
        "type": "string"
      }
    },
    "myName": {
      "type": "string",
      "description": "用户自己的称呼；只有系统提示说还不知道用户是谁时才填，填用户告诉你的名字"
    },
    "name": {
      "type": "string",
      "description": "账本名称，如「冲绳 2026.10」"
    },
    "note": {
      "type": "string",
      "description": "一句话描述：去哪、怎么玩、住哪，供之后记账参考"
    },
    "settlementCurrency": {
      "type": "string",
      "description": "最后结算用的币种 ISO 代码，省略表示与记账币种相同"
    },
    "startsOn": {
      "type": "string",
      "description": "开始日期 yyyy-MM-dd"
    }
  }
};

export const proposeLedgerSchema = {
  ...ledgerSchema,
  properties: {
    ...ledgerSchema.properties,
    timeZone: { type: 'string', description: '目的地的 IANA 时区，如 Asia/Tokyo；按目的地推断' },
    stays: {
      type: 'array',
      description: '住宿分段，只在用户说了住哪几晚时填；需要先有 startsOn 和 endsOn',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['area', 'checkIn', 'checkOut'],
        properties: {
          area: { type: 'string', description: '住在哪一片，如「那霸」「恩纳」' },
          checkIn: { type: 'string', description: '入住日期 yyyy-MM-dd' },
          checkOut: { type: 'string', description: '退房日期 yyyy-MM-dd' },
        },
      },
    },
  },
};

const expenseDescription = "为一张账单生成一张待确认记账卡片；逐项目分摊时用 items，按指定金额分摊时用 shares，一次确认整张账单。";

export function toolDefinitions(scope: 'ledger' | 'home'): ToolDefinition[] {
  return scope === 'ledger'
    ? [
        { name: 'propose_expense', label: "记账卡片", description: expenseDescription, parameters: expenseSchema },
        { name: 'propose_repayment', label: "还款卡片", description: "成员之间直接转账还钱（不是消费）时，生成一张待确认还款卡片。", parameters: repaymentSchema },
        { name: 'propose_plans', label: "行程卡片", description: "把一到八条 plan 做成一张待确认的行程卡片，用户勾选后加入行程；没有日期的是「想去」。", parameters: plansSchema },
      ]
    : [
        { name: 'propose_ledger', label: "新建账本卡片", description: "用户要开始一段新的旅行或聚会时，生成一张待确认的新建账本卡片。", parameters: proposeLedgerSchema },
      ];
}
