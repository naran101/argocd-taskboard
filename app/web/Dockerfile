FROM nginx/nginx-unprivileged:1.30.9-alpine-slim
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY public /usr/share/nginx/html
EXPOSE 8080
