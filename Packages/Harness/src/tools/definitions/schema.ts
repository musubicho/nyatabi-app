export const text = (description: string) => ({ type: 'string', description });
export const names = (description: string) => ({ type: 'array', description, items: { type: 'string' } });
