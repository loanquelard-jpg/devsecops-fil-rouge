FROM python:3.12
ADD . /app
WORKDIR /app
RUN pip install -r app/requirements.txt
EXPOSE 5000
CMD python app/app.py
