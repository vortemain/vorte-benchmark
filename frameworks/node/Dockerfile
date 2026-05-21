FROM node:22-slim

WORKDIR /app
COPY package.json .
RUN npm install --omit=dev
COPY app.js .

EXPOSE 8001

CMD ["node", "app.js"]
